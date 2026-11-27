/// Byte progress of a download. [fraction] is null when unknown.
class TransferProgress {
  const TransferProgress(this.stage, this.done, this.total);

  final TransferStage stage;
  final int done;
  final int? total;

  double? get fraction =>
      total == null || total == 0 ? null : (done / total!).clamp(0.0, 1.0);
}

enum TransferStage { preparing, transferring, verifying, extracting, done }

class DownloadException implements Exception {
  const DownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cooperative cancellation for downloads.
class TransferCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

String formatBytes(int? bytes) {
  if (bytes == null) return 'Unknown';
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  return '${(bytes / mb).toStringAsFixed(0)} MB';
}
