// A small, pure-Dart .xlsx writer (SpreadsheetML in a zip) for the attendance
// report. Written on top of `archive` (already a dependency) because the
// `excel` package pins archive ^3 and would clash with archive ^4.
// Text is stored as inline strings (UTF-8), so Bangla survives in Excel,
// LibreOffice and Google Sheets. Supports: several sheets, a few cell styles
// (bold title, header, centred, status colours, "85%"), column widths and
// frozen header rows / columns.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Look of one cell; the writer maps each to a fixed `cellXfs` index.
enum SheetStyle { plain, title, header, center, present, absent, late, leave, percent, total }

/// One cell: [text], or a whole [number] (then [text] is ignored), or empty.
class SheetCell {
  const SheetCell(this.text, {this.style = SheetStyle.plain}) : number = null;
  const SheetCell.number(int this.number, {this.style = SheetStyle.center}) : text = '';
  const SheetCell.blank() : text = '', number = null, style = SheetStyle.plain;

  final String text;
  final int? number;
  final SheetStyle style;

  bool get isEmpty => number == null && text.isEmpty;

  /// The value as one CSV cell: percent numbers get their `%`.
  String get csvText {
    final int? n = number;
    if (n == null) return text;
    return style == SheetStyle.percent ? '$n%' : '$n';
  }
}

/// One worksheet: rows of cells (ragged rows are fine).
class SheetData {
  const SheetData({
    required this.name,
    required this.rows,
    this.freezeRows = 0,
    this.freezeCols = 0,
    this.tableStartRow = 0,
  });

  /// Tab name (made valid and unique by [writeXlsx]).
  final String name;
  final List<List<SheetCell>> rows;

  /// Rows / columns kept in view while scrolling.
  final int freezeRows;
  final int freezeCols;

  /// First row that counts for the column widths (title rows above it may
  /// spill over the empty cells to their right).
  final int tableStartRow;
}

const String _nsMain = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const String _nsRel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const String _nsPkgRel = 'http://schemas.openxmlformats.org/package/2006/relationships';

/// Excel tab names: at most 31 characters, none of `[]:*?/\`, not empty,
/// unique (case-insensitive) within the file.
String safeSheetName(String raw, Set<String> used) {
  String base = raw.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  base = base.replaceAll(RegExp(r"^'+|'+$"), '');
  if (base.isEmpty) base = 'Sheet';
  String pick(String candidate) => candidate.length <= 31 ? candidate : candidate.substring(0, 31).trimRight();
  String name = pick(base);
  int n = 2;
  while (used.contains(name.toLowerCase())) {
    final String suffix = ' ($n)';
    final String head = base.length + suffix.length <= 31 ? base : base.substring(0, 31 - suffix.length);
    name = '${head.trimRight()}$suffix';
    n++;
  }
  used.add(name.toLowerCase());
  return name;
}

/// 0 -> A, 25 -> Z, 26 -> AA.
String xlsxColumn(int index) {
  int i = index;
  final StringBuffer sb = StringBuffer();
  do {
    sb.write(String.fromCharCode(0x41 + i % 26));
    i = i ~/ 26 - 1;
  } while (i >= 0);
  return sb.toString().split('').reversed.join();
}

String _esc(String s) {
  final StringBuffer sb = StringBuffer();
  for (final int r in s.runes) {
    // XML 1.0 forbids most control characters; drop them.
    if (r < 0x20 && r != 0x09 && r != 0x0A && r != 0x0D) continue;
    if (r == 0xFFFE || r == 0xFFFF) continue;
    switch (r) {
      case 0x26:
        sb.write('&amp;');
      case 0x3C:
        sb.write('&lt;');
      case 0x3E:
        sb.write('&gt;');
      case 0x22:
        sb.write('&quot;');
      case 0x27:
        sb.write('&apos;');
      default:
        sb.writeCharCode(r);
    }
  }
  return sb.toString();
}

int _styleIndex(SheetStyle s) => switch (s) {
      SheetStyle.plain => 0,
      SheetStyle.title => 1,
      SheetStyle.header => 2,
      SheetStyle.center => 3,
      SheetStyle.present => 4,
      SheetStyle.absent => 5,
      SheetStyle.late => 6,
      SheetStyle.leave => 7,
      SheetStyle.percent => 8,
      SheetStyle.total => 9,
    };

String _xf({int numFmt = 0, int font = 0, int fill = 0, bool center = false, bool wrap = false}) {
  final String align = center || wrap
      ? '<alignment${center ? ' horizontal="center"' : ''} vertical="center"${wrap ? ' wrapText="1"' : ''}/>'
      : '';
  return '<xf numFmtId="$numFmt" fontId="$font" fillId="$fill" borderId="0" xfId="0"'
      '${numFmt != 0 ? ' applyNumberFormat="1"' : ''}'
      '${font != 0 ? ' applyFont="1"' : ''}'
      '${fill != 0 ? ' applyFill="1"' : ''}'
      '${align.isNotEmpty ? ' applyAlignment="1">$align</xf>' : '/>'}';
}

String _fill(String rgb) =>
    '<fill><patternFill patternType="solid"><fgColor rgb="FF$rgb"/><bgColor indexed="64"/></patternFill></fill>';

String _stylesXml() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<styleSheet xmlns="$_nsMain">'
    '<numFmts count="1"><numFmt numFmtId="164" formatCode="0&quot;%&quot;"/></numFmts>'
    '<fonts count="3">'
    '<font><sz val="11"/><name val="Calibri"/></font>'
    '<font><b/><sz val="11"/><name val="Calibri"/></font>'
    '<font><b/><sz val="13"/><name val="Calibri"/></font>'
    '</fonts>'
    '<fills count="7">'
    '<fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill>'
    '${_fill('E3E8EF')}${_fill('DDF2E3')}${_fill('F9D9D6')}${_fill('FCEBC5')}${_fill('D8E8F7')}'
    '</fills>'
    '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="10">'
    '${_xf()}'
    '${_xf(font: 2)}'
    '${_xf(font: 1, fill: 2, center: true, wrap: true)}'
    '${_xf(center: true)}'
    '${_xf(fill: 3, center: true)}'
    '${_xf(fill: 4, center: true)}'
    '${_xf(fill: 5, center: true)}'
    '${_xf(fill: 6, center: true)}'
    '${_xf(numFmt: 164, center: true)}'
    '${_xf(font: 1, center: true)}'
    '</cellXfs>'
    '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
    '</styleSheet>';

double _width(SheetData sheet, int col) {
  int longest = 0;
  for (int r = sheet.tableStartRow; r < sheet.rows.length; r++) {
    final List<SheetCell> row = sheet.rows[r];
    if (col >= row.length) continue;
    final SheetCell c = row[col];
    final int len = c.number != null ? c.number.toString().length + 1 : c.text.runes.length;
    if (len > longest) longest = len;
  }
  return (longest + 3).clamp(6, 40).toDouble();
}

String _sheetXml(SheetData sheet, {required bool selected}) {
  final StringBuffer sb = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write('<worksheet xmlns="$_nsMain">');
  int maxCols = 0;
  for (final List<SheetCell> row in sheet.rows) {
    if (row.length > maxCols) maxCols = row.length;
  }
  sb.write('<sheetViews><sheetView workbookViewId="0"${selected ? ' tabSelected="1"' : ''}>');
  final int fr = sheet.freezeRows;
  final int fc = sheet.freezeCols;
  if (fr > 0 || fc > 0) {
    final String topLeft = '${xlsxColumn(fc)}${fr + 1}';
    final String pane = fr > 0 && fc > 0 ? 'bottomRight' : (fr > 0 ? 'bottomLeft' : 'topRight');
    sb.write('<pane${fc > 0 ? ' xSplit="$fc"' : ''}${fr > 0 ? ' ySplit="$fr"' : ''}'
        ' topLeftCell="$topLeft" activePane="$pane" state="frozen"/>');
    if (fr > 0 && fc > 0) {
      sb.write('<selection pane="topRight"/><selection pane="bottomLeft"/>');
    }
    sb.write('<selection pane="$pane" activeCell="$topLeft" sqref="$topLeft"/>');
  }
  sb.write('</sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/>');
  if (maxCols > 0) {
    sb.write('<cols>');
    for (int c = 0; c < maxCols; c++) {
      final double w = c == 0 ? 8 : _width(sheet, c);
      sb.write('<col min="${c + 1}" max="${c + 1}" width="${w.toStringAsFixed(1)}" customWidth="1"/>');
    }
    sb.write('</cols>');
  }
  sb.write('<sheetData>');
  for (int r = 0; r < sheet.rows.length; r++) {
    final List<SheetCell> row = sheet.rows[r];
    final StringBuffer cells = StringBuffer();
    for (int c = 0; c < row.length; c++) {
      final SheetCell cell = row[c];
      final int s = _styleIndex(cell.style);
      if (cell.isEmpty && s == 0) continue;
      final String ref = '${xlsxColumn(c)}${r + 1}';
      if (cell.number != null) {
        cells.write('<c r="$ref" s="$s"><v>${cell.number}</v></c>');
      } else if (cell.text.isEmpty) {
        cells.write('<c r="$ref" s="$s"/>');
      } else {
        cells.write('<c r="$ref" s="$s" t="inlineStr"><is><t xml:space="preserve">${_esc(cell.text)}</t></is></c>');
      }
    }
    if (cells.isEmpty) continue;
    sb.write('<row r="${r + 1}">$cells</row>');
  }
  sb.write('</sheetData></worksheet>');
  return sb.toString();
}

/// The bytes of an .xlsx file with one worksheet per entry of [sheets]
/// (at least one: an empty list gives one empty sheet).
Uint8List writeXlsx(List<SheetData> sheets) {
  final List<SheetData> list = sheets.isEmpty
      ? const <SheetData>[SheetData(name: 'Sheet', rows: <List<SheetCell>>[])]
      : sheets;
  final Set<String> used = <String>{};
  final List<String> names = <String>[for (final SheetData s in list) safeSheetName(s.name, used)];

  final Archive zip = Archive();
  void add(String path, String xml) => zip.addFile(ArchiveFile.bytes(path, utf8.encode(xml)));

  const String head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  add(
    '[Content_Types].xml',
    '$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '${[for (int i = 1; i <= list.length; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
        '</Types>',
  );
  add(
    '_rels/.rels',
    '$head<Relationships xmlns="$_nsPkgRel">'
        '<Relationship Id="rId1" Type="$_nsRel/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
  );
  add(
    'xl/workbook.xml',
    '$head<workbook xmlns="$_nsMain" xmlns:r="$_nsRel"><bookViews><workbookView/></bookViews><sheets>'
        '${[for (int i = 0; i < list.length; i++) '<sheet name="${_esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
        '</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '$head<Relationships xmlns="$_nsPkgRel">'
        '${[for (int i = 1; i <= list.length; i++) '<Relationship Id="rId$i" Type="$_nsRel/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}'
        '<Relationship Id="rId${list.length + 1}" Type="$_nsRel/styles" Target="styles.xml"/>'
        '</Relationships>',
  );
  add('xl/styles.xml', _stylesXml());
  for (int i = 0; i < list.length; i++) {
    add('xl/worksheets/sheet${i + 1}.xml', _sheetXml(list[i], selected: i == 0));
  }
  return ZipEncoder().encodeBytes(zip);
}
