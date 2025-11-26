import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';

class ScannerUtils {
  ScannerUtils._();

  static Future<CameraDescription> getCamera(CameraLensDirection dir) async {
    return availableCameras().then(
          (List<CameraDescription> cameras) => cameras.firstWhere(
            (CameraDescription camera) => camera.lensDirection == dir,
      ),
    );
  }

  static Future<dynamic> detect({
    required CameraImage image,
    required Future<dynamic> Function(InputImage image) detectInImage,
    required int imageRotation,
  }) async {
    try {
      final InputImage? inputImage = _buildInputImage(image, imageRotation);

      if (inputImage == null) {
        if (kDebugMode) {
          print('Failed to build InputImage - format not supported');
        }
        return null;
      }

      return await detectInImage(inputImage);
    } catch (e) {
      if (kDebugMode) {
        print('Error in detect: $e');
      }
      return null;
    }
  }

  static InputImage? _buildInputImage(
      CameraImage image,
      int rotationDegrees,
      ) {
    try {
      // Get the image rotation
      final rotation = _rotationIntToInputImageRotation(rotationDegrees);

      // Determine the correct InputImageFormat
      final InputImageFormat? format;
      final Uint8List bytes;

      if (Platform.isAndroid) {
        // For Android, check the format group
        if (image.format.group == ImageFormatGroup.nv21) {
          // If already NV21, use directly
          format = InputImageFormat.nv21;
          bytes = image.planes[0].bytes;

          if (kDebugMode) {
            print('Android - Format: NV21 (direct), Size: ${image.width}x${image.height}');
          }
        } else {
          // If YUV420, convert to NV21
          format = InputImageFormat.nv21;
          bytes = _convertYUV420ToNV21(image);

          if (kDebugMode) {
            print('Android - Format: NV21 (converted), Size: ${image.width}x${image.height}');
          }
        }
      } else if (Platform.isIOS) {
        // For iOS, use BGRA8888
        format = InputImageFormat.bgra8888;
        bytes = image.planes[0].bytes;

        if (kDebugMode) {
          print('iOS - Format: BGRA8888, Size: ${image.width}x${image.height}');
        }
      } else {
        if (kDebugMode) {
          print('Unsupported platform');
        }
        return null;
      }

      final metadata = InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: Platform.isAndroid
            ? image.width  // For NV21, bytesPerRow equals width
            : image.planes[0].bytesPerRow,
      );

      return InputImage.fromBytes(
        bytes: bytes,
        metadata: metadata,
      );
    } catch (e) {
      if (kDebugMode) {
        print('Error building InputImage: $e');
      }
      return null;
    }
  }

  static Uint8List _convertYUV420ToNV21(CameraImage image) {
    final int width = image.width;
    final int height = image.height;
    final int ySize = width * height;
    final int uvSize = width * height ~/ 2;

    final Uint8List nv21 = Uint8List(ySize + uvSize);

    // Get the three planes
    final Plane yPlane = image.planes[0];
    final Plane uPlane = image.planes[1];
    final Plane vPlane = image.planes[2];

    // Copy Y plane
    int yIndex = 0;
    for (int row = 0; row < height; row++) {
      for (int col = 0; col < width; col++) {
        nv21[yIndex++] = yPlane.bytes[row * yPlane.bytesPerRow + col];
      }
    }

    // Interleave V and U planes (NV21 format is YYYYYYYYVUVUVU)
    int uvIndex = ySize;
    final int uvRowStride = uPlane.bytesPerRow;
    final int uvPixelStride = 2; // UV planes typically have stride of 2

    for (int row = 0; row < height ~/ 2; row++) {
      for (int col = 0; col < width ~/ 2; col++) {
        final int index = row * uvRowStride + col * uvPixelStride;

        // Check bounds before accessing
        if (index < vPlane.bytes.length && index < uPlane.bytes.length) {
          // NV21 format: V comes before U
          nv21[uvIndex++] = vPlane.bytes[index];
          nv21[uvIndex++] = uPlane.bytes[index];
        }
      }
    }

    if (kDebugMode) {
      print('Converted YUV420 to NV21: ${nv21.length} bytes');
    }

    return nv21;
  }

  static InputImageRotation _rotationIntToInputImageRotation(int rotation) {
    switch (rotation) {
      case 0:
        return InputImageRotation.rotation0deg;
      case 90:
        return InputImageRotation.rotation90deg;
      case 180:
        return InputImageRotation.rotation180deg;
      case 270:
        return InputImageRotation.rotation270deg;
      default:
        if (kDebugMode) {
          print('Unknown rotation: $rotation, defaulting to 0');
        }
        return InputImageRotation.rotation0deg;
    }
  }
}

extension ScaleOffset on Offset {
  Offset scale(double scaleX, double scaleY) {
    return Offset(dx * scaleX, dy * scaleY);
  }
}