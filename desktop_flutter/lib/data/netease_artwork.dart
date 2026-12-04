import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Reads an album cover from NetEase's search and song detail responses.
String neteaseAlbumArtwork(Map<String, dynamic> album) {
  for (final field in ['picUrl', 'blurPicUrl']) {
    final value = album[field];
    if (value is! String) continue;
    final url = value.trim();
    final uri = Uri.tryParse(url.startsWith('//') ? 'https:$url' : url);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.authority.contains('@')) {
      continue;
    }
    if (uri.scheme == 'http' && uri.host.endsWith('.music.126.net')) {
      return uri.replace(scheme: 'https').toString();
    }
    return uri.toString();
  }

  // Prefer the string forms: picture IDs can exceed 2^53 and the CDN
  // signature uses the exact decimal digits.
  for (final field in ['picId_str', 'pic_str', 'picId', 'pic']) {
    final value = album[field];
    if (value is! String && value is! int) continue;
    final id = value.toString().trim();
    if (!_pictureId.hasMatch(id)) continue;
    final xor = [
      for (var i = 0; i < id.length; i++)
        id.codeUnitAt(i) ^ _cdnSalt.codeUnitAt(i % _cdnSalt.length),
    ];
    final signature = base64UrlEncode(md5.convert(xor).bytes);
    return 'https://p1.music.126.net/$signature/$id.jpg';
  }
  return '';
}

const _cdnSalt = r'3go8&$8*3*3h0k(2)2';
final _pictureId = RegExp(r'^[1-9][0-9]*$');
