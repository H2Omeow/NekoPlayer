import 'bili_replies.dart';

typedef ReplyThreadPage = ({List<BiliReply> items, int total});

/// 最多翻这么多页，够在一百多万条里找到。
const _maxLookups = 16;

/// 回复按发布时间从早到晚分页，所以不用一页页翻：按时间二分找到 [target] 在哪一页。
/// [count] 是大概有多少条。被删了或者顺序不对时返回 null。
Future<({int page, int index, ReplyThreadPage content})?> locateReply(
  BiliReply target,
  int count,
  Future<ReplyThreadPage> Function(int page) fetch,
) async {
  const size = BiliReplyApi.pageSize;
  var low = 1;
  var high = ((count + size - 1) ~/ size).clamp(1, 1 << 30);
  for (var i = 0; i < _maxLookups && low <= high; i++) {
    final page = (low + high) ~/ 2;
    final content = await fetch(page);
    final items = content.items;
    final index = items.indexWhere((item) => item.rpid == target.rpid);
    if (index >= 0) return (page: page, index: index, content: content);
    // 删掉的也算在总数里，后面几页可能是空的
    if (items.isEmpty || target.ctime <= items.first.ctime) {
      high = page - 1;
    } else if (target.ctime >= items.last.ctime) {
      low = page + 1;
      // 总数是刚打开评论区时的，后来又有人回复就不够了
      if (low > high && page * size < content.total) high = low;
    } else {
      // 时间落在这一页里却没有它：已经被删了
      return null;
    }
  }
  return null;
}
