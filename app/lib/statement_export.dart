import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'book.dart';
import 'period.dart' show stamp;

part 'statement_workbook.dart';

enum StatementFormat { csv, excel }

enum SheetGrouping { month, year, all }

// Only copy immutable posted entries and display names. Never send the book,
// its pictures, draft, pending schedules or device preferences to the worker.
class StatementExport {
  static const sheetLimit = 20000;

  StatementExport(LedgerBook book, {this.english = false})
    : _epoch = today,
      _entries = book.records.values.toList(growable: false),
      _accounts = {for (final a in book.accounts) a.id: a.name},
      _categories = {for (final c in book.categories) c.id: (c.name, c.parent)};

  final bool english;
  final DateTime _epoch;
  final Entries _entries;
  final Map<String, String> _accounts;
  final Map<String, (String, String)> _categories;

  Future<Uint8List> encode(
    StatementFormat format, {
    SheetGrouping grouping = SheetGrouping.month,
  }) => Isolate.run(() {
    setBookDay(_epoch);
    _entries.sort(compareEntries);
    return format == StatementFormat.csv ? _csv() : _workbook(this, grouping);
  });

  String _label(String zh, String en) => english ? en : zh;

  String _type(Entry e) {
    if (e.isRefund) return _label('退款', 'Refund');
    if (e.link.startsWith('fee:')) return _label('手续费', 'Fee');
    if (e.correction) return _label('余额调整', 'Adjustment');
    if (e.transfer) return _label('转账', 'Transfer');
    return e.income ? _label('收入', 'Income') : _label('支出', 'Expense');
  }

  // Amount is in the actual account currency. A transfer occupies one line,
  // with the receiving side in its own columns. Refunds have their own type.
  List<Object?> _row(Entry e) {
    final category = _categories[e.categoryId];
    final parent = _categories[category?.$2];
    final fee = e.link.startsWith('fee:');
    return [
      dateAt(e.day),
      e.dateOnly ? null : _Clock(e.time),
      _type(e),
      e.title,
      _Money(e.isRefund ? -e.raw : e.raw, e.unit),
      e.unit,
      _accounts[e.account],
      if (e.counts) parent?.$1 ?? category?.$1 ?? e.category else null,
      if (parent != null) category?.$1 else null,
      e.note,
      if (e.flow == Flow.expense)
        (e.excludeBudget ? _label('否', 'No') : _label('是', 'Yes'))
      else
        null,
      if (e.transfer) _accounts[e.to] else null,
      if (e.transfer) _Money(e.received, e.targetUnit) else null,
      if (e.transfer) e.targetUnit else null,
      if (e.billPrice case final price?)
        _Money(price.raw, price.unit)
      else
        null,
      e.billPrice?.unit,
      e.id,
      fee ? e.link.substring(4) : e.refundOf,
      e.occurrence,
    ];
  }

  Uint8List _csv() {
    final output = BytesBuilder(copy: false)..add(const [0xef, 0xbb, 0xbf]);
    void line(Iterable<Object?> row) {
      output.add(utf8.encode('${row.map(_csvField).join(',')}\r\n'));
    }

    line(_columns.map((c) => _label(c.$1, c.$2)));
    for (final e in _entries) {
      line(_row(e));
    }
    return output.takeBytes();
  }
}

typedef _Column = (String, String, int);

const _columns = <_Column>[
  ('日期', 'Date', 16),
  ('时间', 'Time', 11),
  ('类型', 'Type', 16),
  ('名称', 'Title', 32),
  ('金额', 'Amount', 20),
  ('币种', 'Currency', 13),
  ('账户', 'Account', 23),
  ('分类', 'Category', 18),
  ('二级分类', 'Subcategory', 19),
  ('备注', 'Note', 38),
  ('计入预算', 'Budgeted', 15),
  ('转入账户', 'To account', 23),
  ('转入金额', 'Received', 20),
  ('转入币种', 'To currency', 16),
  ('订阅原价', 'Original price', 20),
  ('原价币种', 'Price currency', 19),
  ('流水编号', 'Entry ID', 25),
  ('关联流水编号', 'Related entry ID', 25),
  ('周期账单期次', 'Bill occurrence', 34),
];

class _Clock {
  const _Clock(this.text);
  final String text;
}

class _Money {
  _Money(int minor, String unit)
    : value = rawUnits(minor, places(unit), compact: false),
      decimals = places(unit);

  final String value;
  final int decimals;
}

// Quotes alone do not stop spreadsheet applications from interpreting a
// user-entered title or note as a formula. Never apply this to numeric cells.
final _formula = RegExp(r'^[\s\x00-\x1f\ufeff]*[=+@＝＋＠－-]|^[\t\r\n]');

String _csvField(Object? cell) {
  if (cell == null) return '';
  if (cell is DateTime) return stamp(cell);
  if (cell is _Clock) return cell.text;
  if (cell is _Money) return cell.value;
  final text = cell.toString();
  final safe = _formula.hasMatch(text) ? "'$text" : text;
  return '"${safe.replaceAll('"', '""')}"';
}
