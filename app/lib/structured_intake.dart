import 'book.dart';
import 'services.dart';

/// Cancellable, read-only extraction. The editor owns the quick draft and
/// decides whether to present a suggestion. No device or UI dependencies.
final class StructuredIntake {
  StructuredIntake(
    this.book,
    this.service, {
    this.deadline = const Duration(seconds: 20),
  });
  final LedgerBook book;
  final OnlineServices service;
  final Duration deadline;
  int _generation = 0;
  void cancel() {
    _generation++;
  }

  Future<IntakeDraft?> speech(
    String transcript, {
    required bool Function() permitted,
  }) async {
    if (!SpeechStructured.canAttempt(transcript)) return null;
    return _extract(
      permitted: () => permitted() && service.canCleanSpeech,
      send: (current) => service.cleanSpeech(transcript, permitted: current),
      decode: (reply) => SpeechStructured.decode(book, transcript, reply),
    );
  }

  Future<List<ReceiptScan>?> image(
    ImageEvidence evidence, {
    required bool Function() permitted,
  }) async {
    if (evidence.lines.isEmpty) return null;
    return _extract(
      permitted: () => permitted() && service.canCleanReceipt,
      send: (current) => service.cleanImage(evidence, permitted: current),
      decode: (reply) {
        final rows = ImageStructured.decodePrepared(
          book,
          evidence.lines,
          reply,
        );
        return rows.isEmpty ? null : rows;
      },
    );
  }

  Future<T?> _extract<T>({
    required bool Function() permitted,
    required Future<String> Function(bool Function()) send,
    required T? Function(String) decode,
  }) async {
    final id = ++_generation, revision = book.revision;
    bool current() =>
        _generation == id && permitted() && book.revision == revision;
    try {
      if (!current()) return null;
      final reply = await send(current).timeout(deadline);
      if (!current() || reply.length > 10000) return null;
      return decode(reply);
    } on Exception {
      return null;
    } finally {
      if (_generation == id) cancel();
    }
  }
}
