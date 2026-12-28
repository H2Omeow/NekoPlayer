import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'file_bytes.dart';

const _maxEntries = 4096;
const _maxIcon = 2 * 1024 * 1024;

/// 从 Windows 程序里取图标。安卓端 PeIcon.kt 是同一套算法，改了要一起改。
/// 没有图标或者不是程序时返回 null；文件坏了会抛错，由调用的人兜底。
img.Image? readProgramIcon(FileBytes file) {
  final dos = file.read(0, 64);
  if (dos.u16(0) != 0x5A4D) return null;
  final pe = dos.u32(0x3C);
  final head = file.read(pe, 24);
  if (head.u32(0) != 0x4550) return null;
  final count = head.u16(6);
  final optionalSize = head.u16(20);
  final optional = file.read(pe + 24, optionalSize);
  final fixed = switch (optional.u16(0)) {
    0x10B => 96,
    0x20B => 112,
    _ => 0,
  };
  final directory = fixed + 2 * 8;
  if (fixed == 0 || directory + 8 > optionalSize || count > 96) return null;
  final table = file.read(pe + 24 + optionalSize, count * 40);
  int? offsetOf(int address) {
    for (var at = 0; at < table.length; at += 40) {
      final start = table.u32(at + 12);
      final virtual = table.u32(at + 8), raw = table.u32(at + 16);
      if (address >= start && address < start + (virtual > raw ? virtual : raw)) {
        return address - start + table.u32(at + 20);
      }
    }
    return null;
  }

  final root = offsetOf(optional.u32(directory));
  if (root == null) return null;

  // 资源是三层目录：类型、名字、语言
  List<_Node> children(int at) {
    final header = file.read(root + at, 16);
    final total = header.u16(12) + header.u16(14);
    final rows = file.read(root + at + 16, (total > _maxEntries ? _maxEntries : total) * 8);
    return [
      for (var i = 0; i < rows.length; i += 8)
        (id: rows.u32(i), at: rows.u32(i + 4) & 0x7FFFFFFF, folder: rows.u32(i + 4) & 0x80000000 != 0),
    ];
  }

  Uint8List? first(_Node? node) {
    final leaf = node != null && node.folder ? children(node.at).firstOrNull : node;
    if (leaf == null || leaf.folder) return null;
    final entry = file.read(root + leaf.at, 16);
    final size = entry.u32(4);
    final at = offsetOf(entry.u32(0));
    return size > _maxIcon || at == null ? null : file.read(at, size);
  }

  final types = children(0);
  _Node? folder(int type) => types.where((node) => node.id == type && node.folder).firstOrNull;
  final groups = folder(14), icons = folder(3);
  if (groups == null || icons == null) return null;
  // 和资源管理器一样用第一组
  final group = first(children(groups.at).firstOrNull);
  if (group == null) return null;
  final sizes = [
    for (var i = 0; i < group.u16(4) && 6 + i * 14 + 14 <= group.length; i++)
      (
        size: group[6 + i * 14] == 0 ? 256 : group[6 + i * 14],
        bits: group.u16(6 + i * 14 + 6),
        id: group.u16(6 + i * 14 + 12),
      ),
  ]..sort((a, b) => a.size != b.size ? b.size - a.size : b.bits - a.bits);
  final images = children(icons.at);
  // 大的、颜色多的先试，坏了就换下一个
  for (final size in sizes) {
    try {
      final bytes = first(images.where((node) => node.id == size.id).firstOrNull);
      final icon = bytes == null ? null : decodeProgramIcon(bytes);
      if (icon != null) return icon;
    } on Object {
      continue;
    }
  }
  return null;
}

typedef _Node = ({int id, int at, bool folder});

/// 一张图标：大尺寸的多半是 PNG，小的是没有文件头的位图，下面跟一层透明蒙版。
img.Image? decodeProgramIcon(Uint8List bytes) {
  if (bytes.length > 8 && bytes.u32(0) == 0x474E5089) return img.decodePng(bytes);
  final header = bytes.u32(0);
  final width = bytes.u32(4);
  // 高度把蒙版也算进去了
  final height = bytes.u32(8) ~/ 2;
  final bits = bytes.u16(14);
  if (header < 40 || header > 1024 || width < 1 || width > 256 || height < 1 || height > 256) return null;
  if (bytes.u32(16) != 0 || !const {1, 4, 8, 24, 32}.contains(bits)) return null;
  final used = bytes.u32(32);
  final colors = bits > 8 ? 0 : (used > 0 && used <= 1 << bits ? used : 1 << bits);
  final pixels = header + colors * 4;
  final stride = (width * bits + 31) ~/ 32 * 4;
  final mask = pixels + stride * height;
  final maskStride = (width + 31) ~/ 32 * 4;
  if (mask > bytes.length) return null;
  final masked = mask + maskStride * height <= bytes.length;
  var transparent = true;
  if (bits == 32) {
    for (var i = pixels + 3; i < mask; i += 4) {
      if (bytes[i] != 0) transparent = false;
    }
  }
  final icon = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    final row = pixels + (height - 1 - y) * stride;
    for (var x = 0; x < width; x++) {
      var at = row + x * bits ~/ 8;
      if (bits <= 8) {
        final index = bytes[at] >> (8 - bits - x * bits % 8) & (1 << bits) - 1;
        if (index >= colors) return null;
        at = header + index * 4;
      }
      // 32 位的自带透明度；全是 0 说明没写，和别的一样看蒙版
      final alpha = bits == 32 && !transparent
          ? bytes[at + 3]
          : masked && bytes[mask + (height - 1 - y) * maskStride + x ~/ 8] >> (7 - x % 8) & 1 == 1
          ? 0
          : 255;
      icon.setPixelRgba(x, y, bytes[at + 2], bytes[at + 1], bytes[at], alpha);
    }
  }
  return icon;
}
