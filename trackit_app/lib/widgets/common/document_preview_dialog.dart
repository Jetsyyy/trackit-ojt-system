import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../services/api_client.dart';
import '../../utils/attachment_kind.dart';
import '../../utils/attachment_launcher.dart';
import '../../utils/file_download.dart';
import '../../utils/document_preview_stub.dart'
    if (dart.library.html) '../../utils/document_preview_web.dart' as platform;

const _maroon = Color(0xFF7A1424);

/// Opens a submitted file for review: on the website a Preview window shows
/// PDFs and images with Download and Print buttons (Word files can't be
/// shown by a browser, so they get a notice and Download). On the Android
/// apps the file opens in the phone's own viewer, as before.
///
/// [url] is the stored file URL (relative ones are resolved against the
/// API); [fileName] is what the student uploaded, used for the title, the
/// file type and the downloaded file's name.
Future<void> showDocumentPreview(
  BuildContext context, {
  required String url,
  String? fileName,
}) async {
  final resolved = ApiClient.resolveUrl(url);
  if (!platform.supportsInlinePreview) {
    final opened = await openAttachment(resolved);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open that file.')),
      );
    }
    return;
  }
  final name = (fileName != null && fileName.trim().isNotEmpty)
      ? fileName.trim()
      : Uri.parse(resolved).pathSegments.lastOrNull ?? 'document';
  await showDialog<void>(
    context: context,
    builder: (_) => _DocumentPreviewDialog(
      url: resolved,
      fileName: name,
      load: () async {
        final response = await http.get(Uri.parse(resolved));
        if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
        return response.bodyBytes;
      },
    ),
  );
}

/// An extra button in the Preview window's action bar (e.g. "Excel").
class PreviewAction {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  const PreviewAction({required this.label, required this.icon, required this.onPressed});
}

/// Previews a file the app builds on request, e.g. the HTE Directory
/// report: [load] fetches it (a PDF or an image), [fileName] names the
/// download. [title] replaces "Preview" above the name, [downloadLabel] the
/// Download button's text, and [extraActions] sit before Print.
Future<void> showGeneratedPreview(
  BuildContext context, {
  required String fileName,
  required Future<List<int>> Function() load,
  String title = 'Preview',
  String downloadLabel = 'Download',
  List<PreviewAction> extraActions = const [],
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _DocumentPreviewDialog(
      fileName: fileName,
      load: () async => Uint8List.fromList(await load()),
      title: title,
      downloadLabel: downloadLabel,
      extraActions: extraActions,
    ),
  );
}

class _DocumentPreviewDialog extends StatefulWidget {
  /// The stored file, when there is one ("Open in new tab" if loading fails).
  final String? url;
  final String fileName;
  final Future<Uint8List> Function() load;
  final String title;
  final String downloadLabel;
  final List<PreviewAction> extraActions;

  const _DocumentPreviewDialog({
    this.url,
    required this.fileName,
    required this.load,
    this.title = 'Preview',
    this.downloadLabel = 'Download',
    this.extraActions = const [],
  });

  @override
  State<_DocumentPreviewDialog> createState() => _DocumentPreviewDialogState();
}

class _DocumentPreviewDialogState extends State<_DocumentPreviewDialog> {
  Uint8List? _bytes;
  String? _blobUrl;
  Widget? _pdfView;
  String? _error;

  late final AttachmentKind _kind = _kindOf(widget.fileName, widget.url);

  static AttachmentKind _kindOf(String fileName, String? url) {
    final byName = attachmentKindOf(fileName);
    if (byName != AttachmentKind.other || url == null) return byName;
    return attachmentKindOf(Uri.parse(url).path);
  }

  String get _mimeType {
    final ext = widget.fileName.split('.').last.toLowerCase();
    switch (_kind) {
      case AttachmentKind.pdf:
        return 'application/pdf';
      case AttachmentKind.image:
        return ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg';
      case AttachmentKind.doc:
      case AttachmentKind.other:
        return 'application/octet-stream';
    }
  }

  bool get _previewable => _kind == AttachmentKind.pdf || _kind == AttachmentKind.image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.load();
      String? blobUrl;
      Widget? pdfView;
      if (_previewable) {
        blobUrl = platform.createBlobUrl(bytes, _mimeType);
        if (_kind == AttachmentKind.pdf) pdfView = platform.pdfFrame(blobUrl);
      }
      if (!mounted) {
        if (blobUrl != null) platform.revokeBlobUrl(blobUrl);
        return;
      }
      setState(() {
        _bytes = bytes;
        _blobUrl = blobUrl;
        _pdfView = pdfView;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.message : 'The preview could not be loaded.');
      }
    }
  }

  @override
  void dispose() {
    final blobUrl = _blobUrl;
    // Printing may still be using it for a moment.
    if (blobUrl != null) {
      Future<void>.delayed(const Duration(minutes: 2), () => platform.revokeBlobUrl(blobUrl));
    }
    super.dispose();
  }

  void _download() {
    final bytes = _bytes;
    if (bytes != null) {
      downloadBytes(filename: widget.fileName, bytes: bytes);
    } else if (widget.url != null) {
      openAttachment(widget.url!);
    }
  }

  void _print() {
    final blobUrl = _blobUrl;
    if (blobUrl == null) return;
    platform.printBlob(blobUrl, isImage: _kind == AttachmentKind.image);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 600;
    final loading = _bytes == null && _error == null;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 40, vertical: narrow ? 16 : 28),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SizedBox(
        width: 960,
        height: size.height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: file name and close.
            Container(
              color: _maroon,
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(
                children: [
                  Icon(attachmentIconOf(_kind), color: Colors.white, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(widget.title, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                        Text(
                          widget.fileName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: const Color(0xFFEDEDED),
                child: loading
                    ? const Center(child: CircularProgressIndicator(color: _maroon))
                    : _error != null
                        ? _Notice(
                            icon: Icons.error_outline,
                            title: _error!,
                            message: widget.url != null
                                ? 'You can still open the file in a new tab.'
                                : 'Close this window and try again.',
                            action: widget.url == null
                                ? null
                                : TextButton.icon(
                                    onPressed: () => openAttachment(widget.url!),
                                    icon: const Icon(Icons.open_in_new, size: 18),
                                    label: const Text('Open in new tab'),
                                  ),
                          )
                        : !_previewable
                            ? const _Notice(
                                icon: Icons.description_outlined,
                                title: "This file can't be previewed",
                                message: 'Word files open on your computer: Download it, then open and print it there.',
                              )
                            : _kind == AttachmentKind.image
                                ? InteractiveViewer(
                                    maxScale: 5,
                                    child: Center(child: Image.memory(_bytes!, fit: BoxFit.contain)),
                                  )
                                : _pdfView!,
              ),
            ),
            // Actions.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFDDDDDD))),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                  OutlinedButton.icon(
                    onPressed: loading ? null : _download,
                    icon: const Icon(Icons.download, size: 18),
                    label: Text(widget.downloadLabel),
                    style: OutlinedButton.styleFrom(foregroundColor: _maroon),
                  ),
                  for (final a in widget.extraActions)
                    OutlinedButton.icon(
                      onPressed: loading ? null : a.onPressed,
                      icon: Icon(a.icon, size: 18),
                      label: Text(a.label),
                      style: OutlinedButton.styleFrom(foregroundColor: _maroon),
                    ),
                  if (_previewable)
                    ElevatedButton.icon(
                      onPressed: _blobUrl == null ? null : _print,
                      icon: const Icon(Icons.print, size: 18),
                      label: const Text('Print'),
                      style: ElevatedButton.styleFrom(backgroundColor: _maroon, foregroundColor: Colors.white),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const _Notice({required this.icon, required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: const Color(0xFF888888)),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Color(0xFF555555))),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}
