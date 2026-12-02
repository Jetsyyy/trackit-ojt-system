// Web-only helpers for the document Preview dialog, selected via the
// conditional import in document_preview_platform.dart. Same dart:html
// approach as file_download_web.dart.
// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

const bool supportsInlinePreview = true;

/// A same-origin blob: URL for [bytes], so the browser can both show the
/// file in an iframe and print it (a file on another site can't be printed
/// from the page).
String createBlobUrl(Uint8List bytes, String mimeType) {
  final blob = html.Blob([bytes], mimeType);
  return html.Url.createObjectUrlFromBlob(blob);
}

void revokeBlobUrl(String url) => html.Url.revokeObjectUrl(url);

int _viewCounter = 0;

/// The browser's own PDF viewer, embedded in the dialog.
Widget pdfFrame(String blobUrl) {
  final viewType = 'trackit-pdf-preview-${_viewCounter++}';
  ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) {
    return html.IFrameElement()
      ..src = blobUrl
      ..style.border = 'none'
      ..style.width = '100%'
      ..style.height = '100%';
  });
  return HtmlElementView(viewType: viewType);
}

/// Opens the browser's print dialog for the file: a hidden iframe loads
/// it (a PDF directly, an image inside a small page) and prints itself.
void printBlob(String blobUrl, {required bool isImage}) {
  final frame = html.IFrameElement()
    ..style.position = 'fixed'
    ..style.right = '0'
    ..style.bottom = '0'
    ..style.width = '0'
    ..style.height = '0'
    ..style.border = 'none';
  if (isImage) {
    frame.srcdoc = '<!doctype html><html><head><style>'
        '@page{margin:12mm}html,body{margin:0}'
        'img{display:block;max-width:100%;max-height:100vh;margin:0 auto}'
        '</style></head><body><img src="$blobUrl"></body></html>';
  } else {
    frame.src = blobUrl;
  }
  frame.onLoad.first.then((_) {
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      _printFrame(frame);
      // Leave it in place long enough for the print dialog to use it.
      Future<void>.delayed(const Duration(minutes: 1), frame.remove);
    });
  });
  html.document.body!.append(frame);
}

void _printFrame(html.IFrameElement frame) {
  try {
    // ignore: avoid_dynamic_calls
    (frame.contentWindow as dynamic).print();
  } catch (_) {
    // Some browsers refuse; fall back to opening it in a new tab, where the
    // browser's own viewer has a Print button.
    html.window.open(frame.src ?? '', '_blank');
  }
}
