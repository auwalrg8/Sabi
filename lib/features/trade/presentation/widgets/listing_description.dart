import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

/// Renders a listing's Markdown description as plain formatted text.
///
/// Deliberately small: headings, bullet/numbered lists, quotes, **bold**,
/// *italic* / _italic_ and `code` are styled; links are shown as
/// "text (url)" and are not tappable; HTML tags are stripped and never
/// rendered. Listing content comes from strangers, so nothing here opens
/// URLs or loads remote content.
class ListingDescription extends StatelessWidget {
  const ListingDescription({super.key, required this.markdown});

  final String markdown;

  @override
  Widget build(BuildContext context) {
    final blocks = parseListingMarkdown(markdown);
    if (blocks.isEmpty) {
      return Text('No description.', style: AppText.body);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final b in blocks)
          Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: _Block(block: b),
          ),
      ],
    );
  }
}

enum MdBlockType { paragraph, heading, bullet, numbered, quote }

class MdBlock {
  final MdBlockType type;
  final String text;

  /// Marker for numbered items ("1."), empty otherwise.
  final String marker;
  const MdBlock(this.type, this.text, [this.marker = '']);
}

final RegExp _htmlTag = RegExp(r'<[^>]*>');
final RegExp _heading = RegExp(r'^#{1,6}\s+');
final RegExp _bullet = RegExp(r'^[-*+]\s+');
final RegExp _numbered = RegExp(r'^(\d{1,3})[.)]\s+');
final RegExp _image = RegExp(r'!\[([^\]]*)\]\(([^)]*)\)');
final RegExp _link = RegExp(r'\[([^\]]+)\]\(([^)\s]+)\)');

/// Splits Markdown into simple blocks. Consecutive text lines are joined
/// into one paragraph; blank lines separate paragraphs.
List<MdBlock> parseListingMarkdown(String source) {
  final text = source
      .replaceAll('\r\n', '\n')
      .replaceAll(_htmlTag, '')
      .replaceAllMapped(_image, (m) => m[1]!.isEmpty ? '' : '[image: ${m[1]}]')
      .replaceAllMapped(_link, (m) => '${m[1]} (${m[2]})');
  final blocks = <MdBlock>[];
  final para = <String>[];

  void flush() {
    if (para.isNotEmpty) {
      blocks.add(MdBlock(MdBlockType.paragraph, para.join(' ')));
      para.clear();
    }
  }

  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || RegExp(r'^([-*_]\s*){3,}$').hasMatch(line)) {
      flush();
      continue;
    }
    if (line.startsWith('```')) {
      flush();
      continue;
    }
    if (_heading.hasMatch(line)) {
      flush();
      blocks.add(MdBlock(MdBlockType.heading, line.replaceFirst(_heading, '')));
    } else if (_bullet.hasMatch(line)) {
      flush();
      blocks.add(MdBlock(MdBlockType.bullet, line.replaceFirst(_bullet, '')));
    } else if (_numbered.hasMatch(line)) {
      flush();
      final m = _numbered.firstMatch(line)!;
      blocks.add(
        MdBlock(
          MdBlockType.numbered,
          line.substring(m.end),
          '${m.group(1)}.',
        ),
      );
    } else if (line.startsWith('>')) {
      flush();
      blocks.add(
        MdBlock(MdBlockType.quote, line.replaceFirst(RegExp(r'^>+\s?'), '')),
      );
    } else {
      para.add(line);
    }
  }
  flush();
  return blocks;
}

/// Inline styling: **bold**, __bold__, *italic*, _italic_, `code`.
List<TextSpan> inlineMarkdownSpans(String text, TextStyle base) {
  final spans = <TextSpan>[];
  final pattern = RegExp(
    r'(\*\*|__)(.+?)\1|(?<![\w*])\*(?!\s)(.+?)\*(?!\w)|(?<!\w)_(?!\s)(.+?)_(?!\w)|`([^`]+)`',
  );
  var last = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start), style: base));
    }
    if (m.group(2) != null) {
      spans.add(
        TextSpan(
          text: m.group(2),
          style: base.copyWith(
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      );
    } else if (m.group(3) != null || m.group(4) != null) {
      spans.add(
        TextSpan(
          text: m.group(3) ?? m.group(4),
          style: base.copyWith(fontStyle: FontStyle.italic),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: m.group(5),
          style: base.copyWith(
            fontFamily: 'monospace',
            color: AppColors.textPrimary,
          ),
        ),
      );
    }
    last = m.end;
  }
  if (last < text.length) {
    spans.add(TextSpan(text: text.substring(last), style: base));
  }
  return spans;
}

class _Block extends StatelessWidget {
  const _Block({required this.block});

  final MdBlock block;

  @override
  Widget build(BuildContext context) {
    final base = AppText.body.copyWith(color: AppColors.textSecondary);
    switch (block.type) {
      case MdBlockType.heading:
        return Text.rich(
          TextSpan(children: inlineMarkdownSpans(block.text, AppText.title)),
        );
      case MdBlockType.bullet:
      case MdBlockType.numbered:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22.w,
              child: Text(
                block.type == MdBlockType.bullet ? '•' : block.marker,
                style: base,
              ),
            ),
            Expanded(
              child: Text.rich(
                TextSpan(children: inlineMarkdownSpans(block.text, base)),
              ),
            ),
          ],
        );
      case MdBlockType.quote:
        return Container(
          padding: EdgeInsets.only(left: 10.w),
          decoration: const BoxDecoration(
            border: Border(
              left: BorderSide(color: AppColors.lineStrong, width: 3),
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: inlineMarkdownSpans(
                block.text,
                base.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
          ),
        );
      case MdBlockType.paragraph:
        return Text.rich(
          TextSpan(children: inlineMarkdownSpans(block.text, base)),
        );
    }
  }
}
