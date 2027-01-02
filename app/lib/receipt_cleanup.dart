import 'book.dart';
import 'services.dart';

/// Per-image snapshot. Only the filtered evidence and editable quick results
/// survive OCR. Changing modes restores the quick results without reading a
/// file again. Never mix fields across images or drop a recognized payment.
final class ReceiptInput {
  ReceiptInput(LedgerBook book, String text)
    : evidence = ImageEvidence.fromOcr(text),
      quick = [
        for (final hit in ReceiptScan.blocks(book, text, partial: true))
          hit.scan,
      ];

  final ImageEvidence evidence;
  final List<ReceiptScan> quick;

  List<ReceiptScan>? reconcile(List<ReceiptScan>? proposal) {
    if (proposal == null || proposal.isEmpty) return null;
    if (quick.any((s) => s.transfer || s.uncertainFlow)) return null;
    final result = [...proposal];
    var start = 0;
    for (final scan in quick) {
      final orig = scan.draft;
      if (orig.incomplete) {
        if (orig.candidates.any(
          (n) => !result.any((r) => r.draft.amount == n),
        )) {
          return null;
        }
        continue;
      }
      final index = result.indexWhere(
        (s) => s.draft.amount == orig.amount && s.draft.income == orig.income,
        start,
      );
      if (index == -1) return null;
      start = index + 1;
      final next = result[index];
      final candidate = next.draft;
      if (scan.hasDate && next.hasDate && orig.day != candidate.day ||
          scan.hasTime && next.hasTime && orig.clock != candidate.clock ||
          (orig.account ?? '').isNotEmpty &&
              (candidate.account ?? '').isNotEmpty &&
              orig.account != candidate.account) {
        return null;
      }
      result[index] = scan.mergeEvidence(next);
    }
    return result;
  }
}
