import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Why an image could not be prepared for upload.
enum ImagePrepFailure {
  /// Not an image we can decode (includes HEIC/HEIF, see [ImagePrep]).
  unsupported,

  /// Too big to process safely, or still above the size limit after
  /// re-encoding at the lowest quality/size we allow.
  tooLarge,
}

class ImagePrepException implements Exception {
  final ImagePrepFailure reason;

  /// Short, user-safe explanation (no file contents or paths).
  final String message;
  const ImagePrepException(this.reason, this.message);

  @override
  String toString() => 'ImagePrepException(${reason.name}): $message';
}

/// A photo ready to upload: always JPEG, no EXIF/XMP/text metadata.
class PreparedImage {
  final Uint8List bytes;
  final int width;
  final int height;
  String get mimeType => 'image/jpeg';
  const PreparedImage(this.bytes, this.width, this.height);
}

/// Downscales, re-encodes and strips metadata from a photo before upload.
///
/// * Decodes JPEG, PNG, WebP, GIF (first frame), BMP and TIFF with the pure
///   Dart `image` package. **HEIC/HEIF cannot be decoded** by that package;
///   such files are rejected with [ImagePrepFailure.unsupported]. In practice
///   the gallery picker already converts HEIC to JPEG when asked to resize
///   (iOS always; Android 9+ through the platform decoder), so this mostly
///   matters for files that bypass the picker's resize step.
/// * Applies the EXIF orientation to the pixels, then drops all EXIF (incl.
///   GPS), so the uploaded file carries no location.
/// * Longest side <= [maxSide] px, JPEG quality [quality]; if the result is
///   above [targetBytes] it retries with lower quality and smaller sizes.
class ImagePrep {
  ImagePrep._();

  static const int defaultMaxSide = 1600;
  static const int defaultQuality = 82;

  /// Aim for photos under 2 MB: fast on mobile data, fine for listings.
  static const int defaultTargetBytes = 2 * 1024 * 1024;

  /// Inputs above this are rejected before decoding (memory safety).
  static const int maxInputBytes = 40 * 1024 * 1024;

  /// Decoding more pixels than this could exhaust memory on cheap phones.
  static const int maxInputPixels = 50 * 1000 * 1000;

  /// Runs [prepareSync] on a background isolate.
  static Future<PreparedImage> prepare(
    Uint8List bytes, {
    int maxSide = defaultMaxSide,
    int quality = defaultQuality,
    int targetBytes = defaultTargetBytes,
    int? hardLimitBytes,
  }) => compute(
    _prepareEntry,
    _PrepArgs(bytes, maxSide, quality, targetBytes, hardLimitBytes),
  );

  static PreparedImage _prepareEntry(_PrepArgs a) => prepareSync(
    a.bytes,
    maxSide: a.maxSide,
    quality: a.quality,
    targetBytes: a.targetBytes,
    hardLimitBytes: a.hardLimitBytes,
  );

  /// True for ISO-BMFF HEIC/HEIF/AVIF containers (`ftyp` box brands).
  static bool looksLikeHeif(Uint8List b) {
    if (b.length < 12) return false;
    if (String.fromCharCodes(b.sublist(4, 8)) != 'ftyp') return false;
    final brand = String.fromCharCodes(b.sublist(8, 12));
    return const {
      'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', //
      'mif1', 'msf1', 'avif', 'avis',
    }.contains(brand);
  }

  /// Synchronous pipeline (used directly by tests).
  ///
  /// Throws [ImagePrepException]. [hardLimitBytes] is the server's limit:
  /// exceeding it after all retries is an error, while [targetBytes] is only
  /// a goal.
  static PreparedImage prepareSync(
    Uint8List bytes, {
    int maxSide = defaultMaxSide,
    int quality = defaultQuality,
    int targetBytes = defaultTargetBytes,
    int? hardLimitBytes,
  }) {
    if (bytes.isEmpty) {
      throw const ImagePrepException(
        ImagePrepFailure.unsupported,
        'empty file',
      );
    }
    if (bytes.length > maxInputBytes) {
      throw const ImagePrepException(
        ImagePrepFailure.tooLarge,
        'photo is too large to process',
      );
    }
    if (looksLikeHeif(bytes)) {
      throw const ImagePrepException(
        ImagePrepFailure.unsupported,
        'HEIC/HEIF photos can\'t be converted here; pick a JPEG or PNG',
      );
    }

    final decoder = img.findDecoderForData(bytes);
    if (decoder == null) {
      throw const ImagePrepException(
        ImagePrepFailure.unsupported,
        'not a supported image (use JPEG, PNG or WebP)',
      );
    }
    final info = decoder.startDecode(bytes);
    if (info != null && info.width * info.height > maxInputPixels) {
      throw const ImagePrepException(
        ImagePrepFailure.tooLarge,
        'photo has too many pixels',
      );
    }

    img.Image? decoded;
    try {
      decoded = decoder.decode(bytes, frame: 0);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null || decoded.width == 0 || decoded.height == 0) {
      throw const ImagePrepException(
        ImagePrepFailure.unsupported,
        'image could not be read',
      );
    }

    // Rotate pixels per EXIF orientation before the EXIF is dropped.
    var base = img.bakeOrientation(decoded);
    if (base.hasAlpha || base.numChannels == 4) {
      // JPEG has no alpha: flatten onto white rather than black.
      final flat = img.Image(
        width: base.width,
        height: base.height,
        numChannels: 3,
      );
      img.fill(flat, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(flat, base);
      base = flat;
    }

    // Progressively smaller/lower quality until under the target.
    final attempts = <(int, int)>[
      (maxSide, quality),
      (maxSide, 70),
      (maxSide < 1280 ? maxSide : 1280, 70),
      (maxSide < 1024 ? maxSide : 1024, 60),
    ];
    PreparedImage? last;
    for (final (side, q) in attempts) {
      final out = _encode(base, side, q);
      last = out;
      if (out.bytes.length <= targetBytes) break;
    }
    if (hardLimitBytes != null && last!.bytes.length > hardLimitBytes) {
      throw const ImagePrepException(
        ImagePrepFailure.tooLarge,
        'photo is still too large after compression',
      );
    }
    return last!;
  }

  static PreparedImage _encode(img.Image src, int maxSide, int quality) {
    var out = src;
    final longest = src.width > src.height ? src.width : src.height;
    if (longest > maxSide) {
      out =
          src.width >= src.height
              ? img.copyResize(
                src,
                width: maxSide,
                interpolation: img.Interpolation.average,
              )
              : img.copyResize(
                src,
                height: maxSide,
                interpolation: img.Interpolation.average,
              );
    } else {
      out = img.Image.from(src);
    }
    // Never upload metadata: EXIF (GPS, camera serial, time) and PNG text.
    out.exif = img.ExifData();
    out.textData = null;
    final jpg = img.encodeJpg(out, quality: quality);
    return PreparedImage(jpg, out.width, out.height);
  }
}

class _PrepArgs {
  final Uint8List bytes;
  final int maxSide;
  final int quality;
  final int targetBytes;
  final int? hardLimitBytes;
  const _PrepArgs(
    this.bytes,
    this.maxSide,
    this.quality,
    this.targetBytes,
    this.hardLimitBytes,
  );
}
