import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfx/pdfx.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/vehicles/data/document_file_repository.dart';
import 'package:url_launcher/url_launcher.dart';

/// Views a vehicle/policy document INSIDE the app — a native PDF reader
/// (pinch-zoom, page count) for PDFs and a pinch-zoom image viewer for
/// photos — instead of handing off to the device's browser. The URL is a
/// signed or authenticated URL; the loader chooses the correct download path.
class DocumentViewerScreen extends ConsumerStatefulWidget {
  const DocumentViewerScreen({
    super.key,
    required this.url,
    required this.title,
    this.mimeType,
    this.refreshSource,
  });

  final String url;
  final String title;
  final String? mimeType;
  final Future<DocumentFileSource?> Function()? refreshSource;

  @override
  ConsumerState<DocumentViewerScreen> createState() =>
      _DocumentViewerScreenState();
}

class _DocumentViewerScreenState extends ConsumerState<DocumentViewerScreen> {
  PdfControllerPinch? _pdfController;
  DocumentFile? _file;
  late DocumentFileSource _source;
  CancelToken? _cancel;
  int _generation = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _source = DocumentFileSource(url: widget.url, mimeType: widget.mimeType);
    _load();
  }

  @override
  void didUpdateWidget(covariant DocumentViewerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.mimeType != widget.mimeType) {
      _source = DocumentFileSource(url: widget.url, mimeType: widget.mimeType);
      _load();
    }
  }

  @override
  void dispose() {
    _generation++;
    _cancel?.cancel();
    _pdfController?.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    final generation = ++_generation;
    _cancel?.cancel();
    final cancel = _cancel = CancelToken();
    final repository = ref.read(documentFileRepositoryProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var source = _source;
      if (refresh && widget.refreshSource != null) {
        source = await widget.refreshSource!() ?? source;
      }
      if (!mounted || generation != _generation) return;
      DocumentFile file;
      try {
        file = await repository.load(source, cancelToken: cancel);
      } on DioException catch (error) {
        // A signed certificate link can expire while the policy list is open.
        final status = error.response?.statusCode;
        if (!refresh &&
            widget.refreshSource != null &&
            (status == 401 || status == 403)) {
          source = await widget.refreshSource!() ?? source;
          if (!mounted || generation != _generation) return;
          file = await repository.load(source, cancelToken: cancel);
        } else {
          rethrow;
        }
      }
      if (!mounted || generation != _generation) return;
      PdfControllerPinch? controller;
      if (file.kind == DocumentFileKind.pdf) {
        final document = await PdfDocument.openData(file.bytes);
        if (!mounted || generation != _generation) {
          await document.close();
          return;
        }
        controller = PdfControllerPinch(document: Future.value(document));
      }
      final previous = _pdfController;
      setState(() {
        _source = source;
        _file = file;
        _pdfController = controller;
        _loading = false;
      });
      previous?.dispose();
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) return;
      if (mounted && generation == _generation) {
        final status = error.response?.statusCode;
        setState(() {
          _error = status == 401 || status == 403
              ? 'This document link has expired or access is unavailable. Try again to refresh it.'
              : 'This document could not be downloaded. Check your connection and try again.';
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = 'This document could not be opened. Please try again.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _openExternally() async {
    final uri = Uri.tryParse(_source.url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: AppColors.forest950,
        foregroundColor: Colors.white,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Open externally',
            onPressed: _openExternally,
            icon: const Icon(Icons.open_in_new_rounded),
          ),
        ],
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    if (_error != null) {
      return _ErrorState(message: _error!, onRetry: () => _load(refresh: true));
    }
    if (_file?.kind == DocumentFileKind.pdf && _pdfController != null) {
      return Stack(
        children: [
          PdfViewPinch(controller: _pdfController!),
          Positioned(
            left: 0,
            right: 0,
            bottom: 14,
            child: Center(child: _PageCounter(controller: _pdfController!)),
          ),
        ],
      );
    }
    if (_file?.kind == DocumentFileKind.image) {
      return PhotoView(
        imageProvider: MemoryImage(_file!.bytes),
        backgroundDecoration: const BoxDecoration(color: Colors.black),
        loadingBuilder: (context, event) =>
            const Center(child: CircularProgressIndicator(color: Colors.white)),
        errorBuilder: (context, error, stackTrace) => _ErrorState(
          message: 'This image could not be loaded.',
          onRetry: () => _load(refresh: true),
        ),
      );
    }
    return _ErrorState(
      message: "This file's format can't be previewed in the app.",
      onRetry: () => _load(refresh: true),
    );
  }
}

class _PageCounter extends StatelessWidget {
  const _PageCounter({required this.controller});

  final PdfControllerPinch controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.pageListenable,
      builder: (context, page, _) {
        final total = controller.pagesCount;
        if (total == null || total <= 1) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .6),
            borderRadius: BorderRadius.circular(30),
          ),
          child: Text(
            'Page $page of $total',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      },
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Colors.white70,
              size: 34,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: onRetry,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                ),
                child: const Text('Try again'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
