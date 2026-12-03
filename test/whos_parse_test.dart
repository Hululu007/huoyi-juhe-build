// whos 解析层单测：XOR 封面解码用 HANDOVER 第十一节的官方
// 测试向量；各数据面解析用按站方结构手写的小样本页（脚本
// 正则口径的最小复刻），验字段落点与去重/阈值行为。
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/actress/whos_parse.dart';

/// HANDOVER 11.2 测试向量密文。
const vectorCipher =
    '39252521226b7e7e277f3934232230277f3c347e383c303634227e30277e3235693'
    '2683568676364603333353469606533333362653530306166676661677f3b213651';
const vectorHash = 'cd8c9d96251bbde814bbb34daa076706';

/// 测试用：把封面 URL 按同法加密（末字节 XOR 密钥）。
String cipherFor(String picUrl, int key) {
  final bytes = picUrl.codeUnits;
  final out = StringBuffer();
  for (final b in bytes) {
    out.write((b ^ key).toRadixString(16).padLeft(2, '0'));
  }
  out.write(key.toRadixString(16).padLeft(2, '0'));
  return out.toString();
}

void main() {
  group('封面密文解码', () {
    test('官方测试向量解出 hash 与播放地址', () {
      final decoded = decodeCover(vectorCipher);
      expect(decoded, isNotNull);
      expect(decoded!.hash, vectorHash);
      expect(decoded.pic, contains('/images/av/$vectorHash.jpg'));
      expect(
        whosM3u8ForHash(decoded.hash),
        'https://v.hersav.me/$vectorHash/$vectorHash.m3u8',
      );
    });

    test('自加密文往返一致；坏密文回 null', () {
      const url =
          'https://v.hersav.me/images/av/0123456789abcdef0123456789abcdef.jpg';
      final decoded = decodeCover(cipherFor(url, 0x5A));
      expect(decoded?.pic, url);
      expect(decoded?.hash, '0123456789abcdef0123456789abcdef');
      expect(decodeCover('zz'), isNull);
      expect(decodeCover(''), isNull);
      expect(decodeCover('abcd'), isNull); // 解得出字节但没有封面 hash
    });
  });

  group('视频列表页', () {
    test('卡片三组解出番号/标题/封面/播放地址', () {
      final page =
          '<a href="/videos/abc-123"><img src="x" '
          'data-cover-src="$vectorCipher" alt="测试标题一"></a>'
          '<a href="/videos/bad-999"><img src="x" '
          'data-cover-src="abcd" alt="坏卡"></a>';
      final records = parseVideoListPage(page, page: 7);
      expect(records, hasLength(1)); // 坏密文卡跳过
      final r = records.single;
      expect(r.code, 'abc-123');
      expect(r.title, '测试标题一');
      expect(r.hash, vectorHash);
      expect(r.m3u8, 'https://v.hersav.me/$vectorHash/$vectorHash.m3u8');
      expect(r.page, 7);
    });
  });

  group('详情页', () {
    test('日期/年份/标签/时长/评分/封面/播放地址齐落', () {
      const page = '<html><head>'
          '<meta property="og:image" content="https://img.example/og.jpg">'
          '</head><body>'
          '<h1>abc-123：详情标题</h1>'
          '<video data-thumbnail="https://img.example/thumb.jpg">'
          '<source src="https://v.hersav.me/aa/aa.m3u8"></video>'
          '<span>发行日期</span><span>2024-05-01</span>'
          '<span>时长：</span><span>120分钟</span>'
          '<div aria-label="评分 8.5"></div>'
          '<h3>标签</h3>'
          '<a href="/tags/a">标签甲</a><a href="/tags/b">标签乙</a>'
          '<a href="/tags/a">标签甲</a>'
          '</body></html>';
      final d = parseDetailPage(page, code: 'abc-123');
      expect(d.title, '详情标题');
      expect(d.pic, 'https://img.example/thumb.jpg'); // data-thumbnail 优先
      expect(d.pubdate, '2024-05-01');
      expect(d.year, '2024');
      expect(d.duration, '120分钟');
      expect(d.rating, '8.5');
      expect(d.tags, ['标签甲', '标签乙']); // 去重保序
      expect(d.playUrl, 'https://v.hersav.me/aa/aa.m3u8');
    });

    test('取不到的字段留空、标题封面用兜底', () {
      final d = parseDetailPage(
        '<html><body>空页</body></html>',
        code: 'x-1',
        fallbackTitle: '列表标题',
        fallbackPic: 'https://img.example/list.jpg',
      );
      expect(d.title, '列表标题');
      expect(d.pic, 'https://img.example/list.jpg');
      expect(d.pubdate, '');
      expect(d.tags, isEmpty);
    });
  });

  group('演员索引与演员页', () {
    test('索引页取名字/作品数/头像，总页数取最大', () {
      const page =
          '<a href="/actresses/%E7%B4%A0%E4%BA%BA/frames">x</a>'
          '<span title="1,234 部作品"></span>'
          '<img src="https://v.hersav.me/actress/avatar/a.jpg">'
          '<a href="/actresses/page-1343">尾页</a>'
          '<a href="/actresses/page-2">2</a>';
      final entries = parseActressIndexPage(page, page: 1);
      expect(entries, hasLength(1));
      expect(entries.single.count, 1234);
      expect(entries.single.pic, contains('actress/avatar/a.jpg'));
      expect(actressIndexTotalPages(page), 1343);
    });

    test('演员页番号去重排序、下划线番号不丢', () {
      const page =
          '<a href="/videos/zzz-9">1</a><a href="/videos/050610_828">2</a>'
          '<a href="/videos/zzz-9">3</a><a href="/videos/abc-1">4</a>';
      expect(parseActressPageCodes(page), ['050610_828', 'abc-1', 'zzz-9']);
    });
  });

  group('帧探索', () {
    test('帧卡取图/时间/标题，番号从标题猜', () {
      const page =
          '<a href="/frames/12345">'
          '<img src="https://f.hersav.me/frames/1.jpg" '
          'data-frame-time="75" alt="ABC-123 某场景"></a>'
          '<a href="/frames/12345">重复</a>'
          '<a href="/frames/type-clothes/page-9">9</a>';
      final frames = parseFramesPage(page, dimSlug: 'clothes', page: 3);
      expect(frames, hasLength(1));
      final f = frames.single;
      expect(f.frameId, '12345');
      expect(f.timeSec, 75);
      expect(f.code, 'abc-123');
      expect(f.dimSlug, 'clothes');
      expect(framesMaxPage(page), 9);
    });

    test('猜番号：FC2 与下划线形态', () {
      expect(guessFrameCode('FC2 PPV 1234567 标题'), contains('fc2'));
      expect(guessFrameCode('没有番号的标题'), '');
    });
  });

  group('专题', () {
    test('列表页取专题卡、详情页取番号、总页数', () {
      const list =
          '<a href="/topics/details/777">'
          '<img src="https://img.example/t.jpg"><h3>专题甲</h3></a>'
          '<a href="/topics/category/story-topic/page-4">4</a>';
      final topics = parseTopicsPage(list, cat: 'story-topic', page: 1);
      expect(topics, hasLength(1));
      expect(topics.single.topicId, '777');
      expect(topics.single.title, '专题甲');
      expect(topicsMaxPage(list), 4);
      const detail =
          '<a href="/videos/ABC-123">x</a><a href="/videos/def-456">y</a>'
          '<a href="/videos/abc-123">z</a>';
      expect(parseTopicDetailCodes(detail), ['abc-123', 'def-456']);
    });
  });

  group('排行榜窗口解析', () {
    test('影片榜窗口卡取番号/标题', () {
      final page =
          '<a href="/videos/abc-123">'
          '<img data-cover-src="$vectorCipher">'
          '<h3 class="line-clamp-2">榜上标题</h3></a>';
      final cards = parseVideoCardsWindow(page);
      expect(cards, hasLength(1));
      expect(cards.single.code, 'abc-123');
      expect(cards.single.title, '榜上标题');
      expect(cards.single.pic, contains(vectorHash));
    });

    test('演员榜窗口卡取名字/头像', () {
      const page =
          '<a href="/actresses/%E7%B4%A0%E4%BA%BA/frames">'
          '<img src="https://v.hersav.me/actress/avatar/a.jpg">'
          '<span>88 部作品</span></a>';
      final cards = parseActressCards(page);
      expect(cards, hasLength(1));
      expect(cards.single.works, '88');
    });
  });
}
