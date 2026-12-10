import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sabi_wallet/services/nostr/image_prep.dart';

/// Noisy in-memory photo so JPEG sizes are realistic.
img.Image _photo(int w, int h, {int channels = 3}) {
  final im = img.Image(width: w, height: h, numChannels: channels);
  var seed = 7;
  for (final p in im) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    p
      ..r = (p.x * 255 ~/ w + seed % 40) % 256
      ..g = (p.y * 255 ~/ h + seed % 50) % 256
      ..b = seed % 256;
    if (channels == 4) p.a = 128;
  }
  return im;
}

bool _contains(Uint8List hay, String needle) {
  final n = needle.codeUnits;
  outer:
  for (var i = 0; i <= hay.length - n.length; i++) {
    for (var j = 0; j < n.length; j++) {
      if (hay[i + j] != n[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  group('ImagePrep', () {
    test('downscales so the longest side is <= 1600 and outputs JPEG', () {
      final src = img.encodePng(_photo(3200, 1800));
      final out = ImagePrep.prepareSync(src);
      expect(out.width, 1600);
      expect(out.height, 900);
      expect(out.mimeType, 'image/jpeg');
      expect(img.findFormatForData(out.bytes), img.ImageFormat.jpg);
      final decoded = img.decodeJpg(out.bytes)!;
      expect(decoded.width, 1600);
    });

    test('keeps small images at their size', () {
      final out = ImagePrep.prepareSync(img.encodeJpg(_photo(400, 300)));
      expect((out.width, out.height), (400, 300));
    });

    test('portrait images are limited on height', () {
      final out = ImagePrep.prepareSync(img.encodeJpg(_photo(1000, 2400)));
      expect(out.height, 1600);
      expect(out.width, closeTo(667, 1));
    });

    test('converts PNG with alpha to JPEG on white', () {
      final png = img.encodePng(_photo(500, 500, channels: 4));
      final out = ImagePrep.prepareSync(png);
      expect(img.findFormatForData(out.bytes), img.ImageFormat.jpg);
      // Transparent areas are flattened onto white, not black.
      final px = img.decodeJpg(out.bytes)!.getPixel(0, 0);
      expect(px.r + px.g + px.b, greaterThan(150));
    });

    test('strips EXIF (GPS, camera make) and applies orientation', () {
      final photo = _photo(300, 200);
      photo.exif.imageIfd.make = 'SabiTestCam';
      photo.exif.imageIfd.orientation = 6; // rotate 90° CW
      photo.exif.gpsIfd[0x0001] = img.IfdValueAscii('N'); // GPSLatitudeRef
      final src = img.encodeJpg(photo);
      // Precondition: the input really carries the metadata.
      expect(_contains(src, 'SabiTestCam'), isTrue);
      final srcDecoded = img.decodeJpg(src)!;
      expect(srcDecoded.exif.gpsIfd.isEmpty, isFalse);

      final out = ImagePrep.prepareSync(src);
      expect(_contains(out.bytes, 'SabiTestCam'), isFalse);
      expect(_contains(out.bytes, 'Exif'), isFalse);
      final decoded = img.decodeJpg(out.bytes)!;
      expect(decoded.exif.isEmpty, isTrue);
      // Orientation 6 was baked into the pixels: 300x200 -> 200x300.
      expect((decoded.width, decoded.height), (200, 300));
    });

    test('rejects HEIC with an honest message', () {
      final heic = Uint8List.fromList([
        0, 0, 0, 24, ...'ftypheic'.codeUnits, 0, 0, 0, 0, //
        ...'mif1heic'.codeUnits,
      ]);
      expect(ImagePrep.looksLikeHeif(heic), isTrue);
      expect(
        () => ImagePrep.prepareSync(heic),
        throwsA(
          isA<ImagePrepException>()
              .having((e) => e.reason, 'reason', ImagePrepFailure.unsupported)
              .having((e) => e.message, 'message', contains('HEIC')),
        ),
      );
    });

    test('rejects non-images and empty input', () {
      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList('hello, not an image'.codeUnits),
      ]) {
        expect(
          () => ImagePrep.prepareSync(bytes),
          throwsA(
            isA<ImagePrepException>().having(
              (e) => e.reason,
              'reason',
              ImagePrepFailure.unsupported,
            ),
          ),
        );
      }
    });

    test('reduces quality/size to reach the target, errors past the limit', () {
      final src = img.encodePng(_photo(1600, 1600));
      final full = ImagePrep.prepareSync(src, targetBytes: 1 << 30);
      final small = ImagePrep.prepareSync(
        src,
        targetBytes: full.bytes.length ~/ 3,
      );
      expect(small.bytes.length, lessThan(full.bytes.length));
      expect(
        () => ImagePrep.prepareSync(src, targetBytes: 10, hardLimitBytes: 10),
        throwsA(
          isA<ImagePrepException>().having(
            (e) => e.reason,
            'reason',
            ImagePrepFailure.tooLarge,
          ),
        ),
      );
    });

    test('rejects oversized input before decoding', () {
      expect(
        () => ImagePrep.prepareSync(Uint8List(ImagePrep.maxInputBytes + 1)),
        throwsA(
          isA<ImagePrepException>().having(
            (e) => e.reason,
            'reason',
            ImagePrepFailure.tooLarge,
          ),
        ),
      );
    });

    test('prepare runs off the UI isolate and gives the same result', () async {
      final src = img.encodeJpg(_photo(2000, 1000));
      final out = await ImagePrep.prepare(src);
      expect((out.width, out.height), (1600, 800));
    });
  });
}
