import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sako/sako.dart';

/// Plain debug screen for testing Sako on a phone (SABI_SAKO_BETA builds
/// only, reached from the Ecash screen). Not the product UI: week 5 builds
/// the styled Send by SMS / Claim screens on the same controllers.
///
/// Never shows token or frame text on screen.
class SakoDebugScreen extends ConsumerStatefulWidget {
  const SakoDebugScreen({super.key});

  @override
  ConsumerState<SakoDebugScreen> createState() => _SakoDebugScreenState();
}

class _SakoDebugScreenState extends ConsumerState<SakoDebugScreen> {
  final _amount = TextEditingController();
  final _number = TextEditingController();
  final _paste = TextEditingController();
  bool _parts = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(sakoReceiveControllerProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _number.dispose();
    _paste.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final send = ref.watch(sakoSendControllerProvider);
    final sendCtl = ref.read(sakoSendControllerProvider.notifier);
    final recv = ref.watch(sakoReceiveControllerProvider);
    final recvCtl = ref.read(sakoReceiveControllerProvider.notifier);
    final flow = send.flow;

    return Scaffold(
      appBar: AppBar(title: const Text('Sako SMS (debug)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Debug build only. Ecash is like cash: anyone who sees the text '
            'can spend it. Use the test mint and small amounts.',
          ),
          const SizedBox(height: 16),
          Text('Send', style: Theme.of(context).textTheme.titleMedium),
          TextField(
            key: const Key('sako-debug-amount'),
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Amount (sats)'),
          ),
          TextField(
            key: const Key('sako-debug-number'),
            controller: _number,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Phone number (optional)',
            ),
          ),
          SwitchListTile(
            key: const Key('sako-debug-parts'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Separate parts (153 characters each)'),
            value: _parts,
            onChanged: (v) => setState(() => _parts = v),
          ),
          ElevatedButton(
            key: const Key('sako-debug-create'),
            onPressed:
                send.busy
                    ? null
                    : () {
                      final sats = int.tryParse(_amount.text);
                      if (sats == null || sats <= 0) return;
                      sendCtl.createAndPrepare(
                        sats,
                        recipient: _number.text,
                        mode: _parts ? SakoMode.parts : SakoMode.single,
                      );
                    },
            child: const Text('Create token and prepare'),
          ),
          if (send.error != null) Text(send.error!),
          if (send.notice != null) Text('Notice: ${send.notice!.name}'),
          if (flow != null) ...[
            Text(
              '${send.amountSats ?? '?'} sats · ${flow.total} part(s) · '
              '${send.segmentCount} SMS · ${send.characterCount} chars · '
              '${flow.sentCount} sent',
            ),
            Text('Status: ${flow.phase.name}'),
            Wrap(
              spacing: 8,
              children: [
                if (flow.phase == SakoSendPhase.ready)
                  ElevatedButton(
                    key: const Key('sako-debug-open'),
                    onPressed: sendCtl.openCurrentPart,
                    child: Text(flow.stepLabel),
                  ),
                if (flow.phase == SakoSendPhase.awaitingConfirmation) ...[
                  ElevatedButton(
                    onPressed: sendCtl.confirmSent,
                    child: const Text('I pressed send'),
                  ),
                  OutlinedButton(
                    onPressed: sendCtl.notSent,
                    child: const Text("It didn't send"),
                  ),
                ],
                OutlinedButton(
                  onPressed: () => sendCtl.copyPart(flow.partNumber),
                  child: Text('Copy part ${flow.partNumber}'),
                ),
                OutlinedButton(
                  onPressed: () => sendCtl.sharePart(flow.partNumber),
                  child: Text('Share part ${flow.partNumber}'),
                ),
                OutlinedButton(
                  onPressed: sendCtl.copyAll,
                  child: const Text('Copy all'),
                ),
                OutlinedButton(
                  onPressed: sendCtl.shareAll,
                  child: const Text('Share all'),
                ),
                for (var i = 1; i <= flow.total; i++)
                  if (flow.phase == SakoSendPhase.ready ||
                      flow.phase == SakoSendPhase.finished)
                    TextButton(
                      onPressed: () => sendCtl.resend(i),
                      child: Text('Resend $i'),
                    ),
                if (!flow.isDone)
                  TextButton(
                    onPressed: sendCtl.cancel,
                    child: const Text('Cancel'),
                  ),
                TextButton(
                  onPressed: sendCtl.reset,
                  child: const Text('Forget'),
                ),
              ],
            ),
          ],
          const Divider(height: 32),
          Text('Receive', style: Theme.of(context).textTheme.titleMedium),
          TextField(
            key: const Key('sako-debug-paste'),
            controller: _paste,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Paste the text message(s) here',
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              ElevatedButton(
                key: const Key('sako-debug-read'),
                onPressed: () async {
                  final text = _paste.text;
                  _paste.clear();
                  await recvCtl.receive(text, SakoInboundSource.clipboard);
                },
                child: const Text('Read pasted text'),
              ),
              OutlinedButton(
                onPressed: recvCtl.pasteFromClipboard,
                child: const Text('From clipboard'),
              ),
            ],
          ),
          if (recv.message != null) Text(recv.message!),
          for (final p in recv.pending)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p.label),
              subtitle: Text('Transfer ${p.key}, expires ${p.expiresAt}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => recvCtl.discardPending(p.key),
              ),
            ),
          Text('Claim: ${recv.status.name}'),
          if (recv.candidate != null) ...[
            Text(
              '${recv.candidate!.amountSats} sats from '
              '${recv.candidate!.mintUrl} '
              '(${recv.candidate!.mintAllowed ? 'in your mint list' : 'UNKNOWN MINT'}), '
              'via ${recv.candidate!.source.name}',
            ),
            Wrap(
              spacing: 8,
              children: [
                if (recv.status == SakoClaimStatus.ready ||
                    recv.status == SakoClaimStatus.failed)
                  ElevatedButton(
                    key: const Key('sako-debug-claim'),
                    onPressed: recvCtl.claim,
                    child: const Text('Claim'),
                  ),
                TextButton(
                  onPressed: recvCtl.dismiss,
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
          if (recv.status == SakoClaimStatus.claimed)
            Text('Claimed ${recv.claimedSats} sats'),
          if (recv.queued > 0) Text('${recv.queued} more waiting'),
        ],
      ),
    );
  }
}
