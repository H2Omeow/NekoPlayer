import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../i18n/tr.dart';
import '../../stats/stats_data.dart';
import '../../stats/stats_report.dart';
import 'stats_text.dart';

const _width = 1080.0;
const _edge = 72.0;
const _ink = Color(0xFFF2EFF4);
const _soft = Color(0xFFABA6AE);
const _accent = Color(0xFFF0546E);

/// 分享用的图，一张长图，宽 1080。不下载封面，断网也做得出来。安卓端的 StatsImage.kt 画的是同一张。
Future<Uint8List> statsImage(StatsReport report, int today, {String? font, List<String>? fallback}) async {
  final music = report.kind == StatKind.music;
  final lines = summary(report).take(3).toList();
  final top = report.topItems.take(5).toList();
  final height = 1010.0 + lines.length * 58 + (top.isEmpty ? 0 : 90 + top.length * 92) + 110;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..isAntiAlias = true;
  const right = _width - _edge;

  // [y] 是文字的底线
  void text(String value, double x, double y, double size, Color color, {bool bold = false, double room = _width - _edge * 2, double align = 0}) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(fontFamily: font, fontFamilyFallback: fallback, fontSize: size, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w400),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: room);
    painter.paint(canvas, Offset(x - painter.width * align, y - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
    painter.dispose();
  }

  canvas.drawRect(Rect.fromLTWH(0, 0, _width, height), paint..color = const Color(0xFF141315));
  var y = 130.0;
  text(music ? tr('我的听歌统计') : tr('我的看视频统计'), _edge, y, 46, _ink, bold: true, room: 560);
  text(rangeLabel(report.range, today), right, y, 36, _soft, align: 1, room: 380);
  y += 160;
  text(statTime(report.totals.seconds), _edge, y, 108, _ink, bold: true);
  if (changeText(report) case final change?) text(change, _edge, y + 62, 34, _soft);

  y += 130;
  const gap = 20.0;
  const width = (right - _edge - gap * 3) / 4;
  for (final (index, (name, value)) in [
    (music ? tr('歌曲') : tr('视频'), report.totals.items),
    (music ? tr('歌手') : tr('UP 主'), report.totals.artists),
    (music ? tr('听歌的天数') : tr('看视频的天数'), report.totals.activeDays),
    (tr('最长连续天数'), report.streak),
  ].indexed) {
    final left = _edge + index * (width + gap);
    canvas.drawRRect(RRect.fromLTRBR(left, y, left + width, y + 170, const Radius.circular(28)), paint..color = const Color(0xFF211F22));
    text('$value', left + 26, y + 84, 54, _ink, bold: true, room: width - 52);
    text(name, left + 26, y + 136, 28, _soft, room: width - 44);
  }

  y += 230;
  final floor = y + 250;
  canvas.drawRect(Rect.fromLTRB(_edge, floor, right, floor + 2), paint..color = const Color(0xFF3A373C));
  final most = report.bars.fold(1, (high, bar) => max(high, bar.seconds));
  final slot = (right - _edge) / report.bars.length;
  final thick = min(slot - 5, 48.0);
  paint.color = _accent;
  for (final (index, bar) in report.bars.indexed) {
    final x = _edge + slot * index + (slot - thick) / 2;
    if (bar.seconds > 0) {
      final high = max(6.0, 250.0 * bar.seconds / most);
      final round = Radius.circular(min(10, min(thick / 2, high)));
      canvas.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(x, floor - high, thick, high), topLeft: round, topRight: round), paint);
    }
    final tick = barTick(report, index);
    if (tick.isNotEmpty) text(tick, x + thick / 2, floor + 42, 26, _soft, align: .5);
  }

  y = floor + 90;
  for (final line in lines) {
    text(line, _edge, y, 38, _ink);
    y += 58;
  }
  if (top.isNotEmpty) {
    y += 40;
    text(music ? tr('听得最多') : tr('看得最多'), _edge, y, 36, _soft);
    y += 74;
    for (final (index, rank) in top.indexed) {
      text('${index + 1}', _edge, y, 38, _soft);
      text([rank.name, rank.detail].where((part) => part.isNotEmpty).join(' - '), _edge + 56, y, 38, _ink, room: 640);
      text(statTime(rank.seconds), right, y, 32, _soft, align: 1, room: 230);
      final part = rank.seconds / max(1, top.first.seconds);
      canvas.drawRRect(
        RRect.fromLTRBR(_edge + 56, y + 20, _edge + 56 + (right - _edge - 56) * part, y + 28, const Radius.circular(4)),
        paint..color = _accent,
      );
      y += 92;
    }
  }
  text('NekoPlayer', _edge, height - 56, 30, _soft);

  final picture = recorder.endRecording();
  final image = await picture.toImage(_width.round(), height.round());
  picture.dispose();
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
