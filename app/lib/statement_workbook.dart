part of 'statement_export.dart';

const _summary = <_Column>[
  ('明细表', 'Sheet', 22),
  ('币种', 'Currency', 14),
  ('流水笔数', 'Entries', 14),
  ('收入', 'Income', 22),
  ('支出（退款前）', 'Gross expenses', 23),
  ('退款', 'Refunds', 22),
  ('收支结余', 'Net income', 22),
];

class _Totals {
  int count = 0;
  BigInt income = BigInt.zero, expenses = BigInt.zero, refunds = BigInt.zero;

  void add(Entry e) {
    count++;
    if (e.isRefund) {
      refunds -= BigInt.from(e.raw);
    } else if (e.income) {
      income += BigInt.from(e.raw);
    } else if (e.flow == Flow.expense) {
      expenses += BigInt.from(e.raw);
    }
  }

  List<Object> row(String sheet, String currency) {
    // Excel retains 15 significant digits. Preserve a larger total as exact
    // decimal text; individual postings never exceed 14 digits.
    Object total(BigInt value) {
      if (value.abs().toString().length <= 15) {
        return _Money(value.toInt(), currency);
      }
      final scale = places(currency);
      final digits = value.abs().toString();
      final point = digits.length - scale;
      return '${value.isNegative ? '-' : ''}${digits.substring(0, point)}${scale == 0 ? '' : '.${digits.substring(point)}'}';
    }

    return [
      sheet,
      currency,
      count,
      total(income),
      total(expenses),
      total(refunds),
      total(income - expenses + refunds),
    ];
  }
}

const _ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _rel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _pkg = 'http://schemas.openxmlformats.org/package/2006';
const _mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml';

Uint8List _workbook(StatementExport source, SheetGrouping grouping) {
  final output = OutputMemoryStream();
  final zip = ZipEncoder()..startEncode(output);
  void add(String path, String content) =>
      zip.add(ArchiveFile.string(path, content));
  final names = [source._label('汇总', 'Summary')];
  final summary = <List<Object>>[];
  final entries = source._entries;

  String group(Entry e) {
    final date = dateAt(e.day);
    return switch (grouping) {
      SheetGrouping.month => '${date.year}-${two(date.month)}',
      SheetGrouping.year => '${date.year}',
      SheetGrouping.all => source._label('全部流水', 'Entries'),
    };
  }

  // Write only one worksheet at a time. Split unusually large groups so
  // the uncompressed XML for a whole ledger is never retained in memory.
  for (int start = 0; start < entries.length;) {
    final name = group(entries[start]);
    int part = 0;
    do {
      final sheet = part++ == 0 ? name : '$name-$part';
      names.add(sheet);
      final totals = <String, _Totals>{};
      final first = start;
      while (start < entries.length &&
          start - first < StatementExport.sheetLimit &&
          group(entries[start]) == name) {
        final e = entries[start++];
        (totals[e.unit] ??= _Totals()).add(e);
      }
      for (final pair in totals.entries) {
        summary.add(pair.value.row(sheet, pair.key));
      }
      zip.add(
        ArchiveFile.bytes(
          'xl/worksheets/sheet${names.length}.xml',
          _sheet(
            _columns,
            entries.getRange(first, start).map(source._row),
            source.english,
          ),
        ),
      );
    } while (start < entries.length && group(entries[start]) == name);
  }
  zip.add(
    ArchiveFile.bytes(
      'xl/worksheets/sheet1.xml',
      _sheet(_summary, summary, source.english, links: true),
    ),
  );
  add('xl/styles.xml', _styles);
  add(
    '_rels/.rels',
    '<Relationships xmlns="$_pkg/relationships">'
        '<Relationship Id="rId1" Type="$_rel/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  final sheets = StringBuffer(), refs = StringBuffer(), types = StringBuffer();
  for (final (i, name) in names.indexed) {
    final id = i + 1;
    sheets.write('<sheet name="$name" sheetId="$id" r:id="rId$id"/>');
    refs.write(
      '<Relationship Id="rId$id" Type="$_rel/worksheet" Target="worksheets/sheet$id.xml"/>',
    );
    types.write(
      '<Override PartName="/xl/worksheets/sheet$id.xml" ContentType="$_mime.worksheet+xml"/>',
    );
  }
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$_ns" xmlns:r="$_rel"><sheets>$sheets</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="$_pkg/relationships">$refs'
        '<Relationship Id="rStyle" Type="$_rel/styles" Target="styles.xml"/></Relationships>',
  );
  add(
    '[Content_Types].xml',
    '<Types xmlns="$_pkg/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="$_mime.sheet.main+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="$_mime.styles+xml"/>$types</Types>',
  );
  zip.endEncode();
  return output.getBytes();
}

final _illegalXml = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]');
final _escapedText = RegExp(r'_x[0-9A-Fa-f]{4}_');
final _origin = DateTime.utc(1899, 12, 30);

// Only generated sheet names are used for internal links. All user-provided
// text is inline string data, never an expression, URL or relationship.
String _text(String value) => value
    .replaceAll(_illegalXml, '\uFFFD')
    .replaceAllMapped(_escapedText, (m) => '_x005F_${m[0]!.substring(1)}')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('\r', '&#13;');

String _cell(String ref, Object? value, {int style = 0}) {
  if (value == null || value == '') return '';
  String number(Object n, int id) => '<c r="$ref" s="$id"><v>$n</v></c>';
  if (value is _Money) {
    return number(value.value, switch (value.decimals) {
      0 => 4,
      2 => 5,
      _ => 6,
    });
  }
  if (value is int) return number(value, 4);
  if (value is DateTime) {
    final date = DateTime.utc(value.year, value.month, value.day);
    final serial = date.difference(_origin).inDays;
    return number(serial < 61 ? serial - 1 : serial, 2);
  }
  if (value is _Clock) {
    final parts = value.text.split(':');
    final h = int.tryParse(parts.first);
    final m = parts.length == 2 ? int.tryParse(parts.last) : null;
    if (h != null && m != null && h < 24 && m < 60) {
      return number((h * 60 + m) / 1440, 3);
    }
    value = value.text;
  }
  return '<c r="$ref" s="$style" t="inlineStr"><is><t xml:space="preserve">${_text(value.toString())}</t></is></c>';
}

Uint8List _sheet(
  List<_Column> columns,
  Iterable<List<Object?>> rows,
  bool english, {
  bool links = false,
}) {
  final bytes = BytesBuilder(copy: false);
  final linkXml = StringBuffer();
  final letters = List.generate(
    columns.length,
    (i) => String.fromCharCode(65 + i),
  );
  final xml = StringBuffer(
    '<worksheet xmlns="$_ns">'
    '<sheetViews><sheetView workbookViewId="0"><pane xSplit="1" ySplit="1" topLeftCell="B2" activePane="bottomRight" state="frozen"/></sheetView></sheetViews>'
    '<sheetFormatPr defaultRowHeight="19"/><cols>',
  );
  for (final (i, col) in columns.indexed) {
    xml.write(
      '<col min="${i + 1}" max="${i + 1}" width="${col.$3}" customWidth="1"/>',
    );
  }
  xml.write('</cols><sheetData><row r="1" ht="27" customHeight="1">');
  for (final (i, col) in columns.indexed) {
    xml.write(_cell('${letters[i]}1', english ? col.$2 : col.$1, style: 1));
  }
  xml.write('</row>');
  int row = 1;
  for (final values in rows) {
    row++;
    xml.write('<row r="$row">');
    for (final (i, value) in values.indexed) {
      xml.write(
        _cell('${letters[i]}$row', value, style: links && i == 0 ? 7 : 0),
      );
    }
    xml.write('</row>');
    if (links) {
      linkXml.write(
        '<hyperlink ref="A$row" location="&apos;${values.first}&apos;!A1"/>',
      );
    }
    if (xml.length >= 65536) {
      bytes.add(utf8.encode(xml.toString()));
      xml.clear();
    }
  }
  xml.write('</sheetData><autoFilter ref="A1:${letters.last}$row"/>');
  if (linkXml.isNotEmpty) xml.write('<hyperlinks>$linkXml</hyperlinks>');
  xml.write('</worksheet>');
  bytes.add(utf8.encode(xml.toString()));
  return bytes.takeBytes();
}

const _styles = '''<styleSheet xmlns="$_ns">
<numFmts count="3">
<numFmt numFmtId="164" formatCode="yyyy-mm-dd"/>
<numFmt numFmtId="165" formatCode="hh:mm"/>
<numFmt numFmtId="166" formatCode="#,##0.00000000"/>
</numFmts>
<fonts count="3">
<font><sz val="11"/><color rgb="FF222936"/><name val="Calibri"/></font>
<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
<font><u/><sz val="11"/><color rgb="FF1469CD"/><name val="Calibri"/></font>
</fonts>
<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FF213855"/><bgColor indexed="64"/></patternFill></fill></fills>
<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="8">
<xf xfId="0" numFmtId="0" fontId="0" fillId="0" borderId="0"/>
<xf xfId="0" numFmtId="0" fontId="1" fillId="2" borderId="0" applyFill="1" applyFont="1" applyAlignment="1"><alignment vertical="center"/></xf>
<xf xfId="0" numFmtId="164" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>
<xf xfId="0" numFmtId="165" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>
<xf xfId="0" numFmtId="3" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>
<xf xfId="0" numFmtId="4" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>
<xf xfId="0" numFmtId="166" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>
<xf xfId="0" numFmtId="0" fontId="2" fillId="0" borderId="0" applyFont="1"/>
</cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
</styleSheet>''';
