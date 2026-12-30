import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/models/ledger_models.dart';
import 'money_format.dart';

class CsvExporter {
  const CsvExporter._();

  static const String utf8Bom = '\uFEFF';

  static String escapeCell(String value, {bool guardFormula = false}) {
    var safe = value;
    if (guardFormula &&
        safe.isNotEmpty &&
        (safe.startsWith('=') ||
            safe.startsWith('+') ||
            safe.startsWith('-') ||
            safe.startsWith('@'))) {
      safe = "'$safe";
    }
    final needsQuote = safe.contains(',') ||
        safe.contains('"') ||
        safe.contains('\n') ||
        safe.contains('\r');
    if (needsQuote) {
      safe = '"${safe.replaceAll('"', '""')}"';
    }
    return safe;
  }

  static String buildMembersCsv(List<Member> members) {
    final dtFmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    final buf = StringBuffer(utf8Bom);
    buf.writeln([
      '会员ID',
      '姓名',
      '手机号',
      '当前余额(元)',
      '备注',
      '建档时间',
      '最近更新时间',
    ].map(escapeCell).join(','));

    for (final m in members) {
      buf.writeln([
        escapeCell(m.id),
        escapeCell(m.name, guardFormula: true),
        escapeCell(m.phone, guardFormula: true),
        escapeCell(MoneyFormat.formatPlain(m.balanceCents)),
        escapeCell(m.note, guardFormula: true),
        escapeCell(dtFmt.format(m.createdAt.toLocal())),
        escapeCell(dtFmt.format(m.updatedAt.toLocal())),
      ].join(','));
    }
    return buf.toString();
  }

  static String buildLedgerCsv(List<LedgerEntry> entries) {
    final dtFmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    final buf = StringBuffer(utf8Bom);
    buf.writeln([
      '流水ID',
      '时间',
      '会员姓名',
      '会员手机号',
      '交易类型',
      '渠道',
      '变动金额(元)',
      '变动后余额(元)',
      '关联原流水ID',
      '备注',
      '幂等请求号',
    ].map(escapeCell).join(','));

    for (final e in entries) {
      buf.writeln([
        escapeCell(e.id),
        escapeCell(dtFmt.format(e.createdAt.toLocal())),
        escapeCell(e.memberName, guardFormula: true),
        escapeCell(e.memberPhone, guardFormula: true),
        escapeCell(e.entryType.label),
        escapeCell(e.paymentChannel.label),
        escapeCell(MoneyFormat.formatPlain(e.amountCents)),
        escapeCell(MoneyFormat.formatPlain(e.balanceAfterCents)),
        escapeCell(e.reversedEntryId ?? ''),
        escapeCell(e.note, guardFormula: true),
        escapeCell(e.requestId),
      ].join(','));
    }
    return buf.toString();
  }

  static Future<ShareResult> exportAndShare({
    required List<Member> members,
    required List<LedgerEntry> entries,
    required String shopName,
  }) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final membersFile = File('${dir.path}/members_$stamp.csv');
    final ledgerFile = File('${dir.path}/ledger_$stamp.csv');

    await membersFile.writeAsString(
      buildMembersCsv(members),
      encoding: utf8,
      flush: true,
    );
    await ledgerFile.writeAsString(
      buildLedgerCsv(entries),
      encoding: utf8,
      flush: true,
    );

    return SharePlus.instance.share(
      ShareParams(
        files: [
          XFile(membersFile.path, mimeType: 'text/csv'),
          XFile(ledgerFile.path, mimeType: 'text/csv'),
        ],
        subject: '$shopName 账本备份 ($stamp)',
        text:
            '$shopName 全量会员（${members.length}人）与流水（${entries.length}笔）CSV 备份，UTF-8 BOM 编码可直接用 Excel/WPS 打开。',
      ),
    );
  }
}
