// Non-web stand-ins for document_preview_web.dart: on the Android apps the
// Preview dialog isn't used (files open in the phone's own viewer).
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

const bool supportsInlinePreview = false;

String createBlobUrl(Uint8List bytes, String mimeType) => '';

void revokeBlobUrl(String url) {}

Widget pdfFrame(String blobUrl) => const SizedBox.shrink();

void printBlob(String blobUrl, {required bool isImage}) {}
