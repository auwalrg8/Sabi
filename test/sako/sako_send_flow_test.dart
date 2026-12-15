import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';

void main() {
  const parts = ['P1', 'P2', 'P3', 'P4'];

  test('four parts: open, confirm, step by step to finished', () {
    var f = SakoSendFlow.start(parts);
    expect(f.phase, SakoSendPhase.ready);
    expect(f.stepLabel, 'Send part 1 of 4');
    for (var i = 1; i <= 4; i++) {
      expect(f.partNumber, i);
      expect(f.currentText, 'P$i');
      expect(f.stepLabel, 'Send part $i of 4');
      f = f.opened();
      expect(f.phase, SakoSendPhase.awaitingConfirmation);
      expect(f.statuses[i - 1], SakoPartStatus.opened);
      f = f.confirmSent();
      expect(f.sentCount, i);
    }
    expect(f.phase, SakoSendPhase.finished);
    expect(f.isDone, isTrue);
    expect(f.stepLabel, 'Done: all 4 sent');
  });

  test('one part says "Send message"', () {
    final f = SakoSendFlow.start(['ONLY']);
    expect(f.stepLabel, 'Send message');
    expect(f.opened().confirmSent().phase, SakoSendPhase.finished);
  });

  test('not sent: the same part is ready again', () {
    var f = SakoSendFlow.start(parts).opened().confirmSent().opened();
    f = f.notSent();
    expect(f.phase, SakoSendPhase.ready);
    expect(f.partNumber, 2);
    expect(f.statuses, [
      SakoPartStatus.sent,
      SakoPartStatus.notSent,
      SakoPartStatus.notSent,
      SakoPartStatus.notSent,
    ]);
  });

  test('resend a part, then continue with the next unsent one', () {
    var f = SakoSendFlow.start(parts);
    f = f.opened().confirmSent().opened().confirmSent(); // 1, 2 sent
    f = f.resend(1);
    expect(f.partNumber, 1);
    f = f.opened().confirmSent();
    expect(f.partNumber, 3, reason: 'skips part 2, already sent');
    f = f.opened().confirmSent().opened().confirmSent();
    expect(f.phase, SakoSendPhase.finished);
    // After finishing, a part can still be sent again.
    f = f.resend(3);
    expect(f.phase, SakoSendPhase.ready);
    expect(f.currentText, 'P3');
    expect(f.opened().confirmSent().phase, SakoSendPhase.finished);
  });

  test('cancel stops the flow', () {
    final f = SakoSendFlow.start(parts).opened().cancel();
    expect(f.phase, SakoSendPhase.cancelled);
    expect(f.stepLabel, 'Stopped');
    expect(f.cancel, throwsStateError);
    expect(f.opened, throwsStateError);
  });

  test('invalid transitions throw', () {
    final f = SakoSendFlow.start(parts);
    expect(f.confirmSent, throwsStateError);
    expect(f.notSent, throwsStateError);
    expect(f.opened().opened, throwsStateError);
    expect(() => f.opened().resend(1), throwsStateError);
    expect(() => f.resend(0), throwsRangeError);
    expect(() => f.resend(5), throwsRangeError);
    expect(() => SakoSendFlow.start(const []), throwsArgumentError);
  });

  test('whole block and toString', () {
    final f = SakoSendFlow.start(parts);
    expect(f.wholeBlock, 'P1\nP2\nP3\nP4');
    expect(f.textOf(3), 'P3');
    expect(f.toString(), isNot(contains('P1')));
    expect(f.toString(), contains('part 1 of 4'));
  });
}
