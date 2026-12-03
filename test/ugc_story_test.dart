import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/ugc_story.dart';
import 'package:fqapp/services/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 短故事（UGC）离线夹具：按上游 Dart 契约造的回包样本。
///
/// 核心侧回包原样透传官方 `cell_data` 流，壳侧的解析与游标推进全在这里
/// 验：请求只带 offset / session_id 两个游标字段，下一页的游标只能来自
/// 上一页回包（`data.next_offset` / `data.session_id`），壳不合成。
Map<String, dynamic> _post({
  required String id,
  String title = '测试短篇',
  String bookId = '7000000000000000001',
  String chapterId = '7000000000000000002',
}) => {
  'post_id': id,
  'relate_book_id': bookId,
  'relate_item_id': chapterId,
  'title': title,
  'pure_content': '这是一个测试短篇的简介。',
  'schema': '',
  'post_cover': {
    'web_url': 'https://example.com/cover-$id.jpg',
    'web_uri': 'cover-$id',
  },
  'user_info': {'user_name': '作者甲'},
};

Map<String, dynamic> _pagePayload({
  required List<Map<String, dynamic>> posts,
  int? nextOffset,
  required bool hasMore,
  String? sessionId,
  bool withCells = true,
}) => {
  'code': 0,
  'data': {
    if (withCells)
      'cell_view': {
        'cell_data': [
          for (final post in posts)
            {
              'mixed_data': {'post_data': post},
            },
          // 没有 post_data 的混排格要跳过，不能凑成空卡。
          {'mixed_data': <String, dynamic>{}},
        ],
      },
    'next_offset': ?nextOffset,
    'has_more': hasMore,
    'session_id': ?sessionId,
  },
};

void main() {
  group('UgcStoryPage.fromPayload', () {
    test('解析帖子卡与服务端游标', () {
      final page = UgcStoryPage.fromPayload(
        _pagePayload(
          posts: [_post(id: '101'), _post(id: '102', title: '第二篇')],
          nextOffset: 20,
          hasMore: true,
          sessionId: 'sess-1',
        ),
      );
      expect(page.items, hasLength(2));
      final first = page.items.first;
      expect(first.postId, '101');
      expect(first.relatedBookId, '7000000000000000001');
      expect(first.relatedChapterId, '7000000000000000002');
      expect(first.title, '测试短篇');
      expect(first.cover, 'https://example.com/cover-101.jpg');
      expect(first.author, '作者甲');
      expect(first.summary, '这是一个测试短篇的简介。');
      expect(page.nextOffset, 20);
      expect(page.sessionId, 'sess-1');
      expect(page.hasMore, isTrue);
    });

    test('合法的终止页可以没有 cell_data', () {
      final page = UgcStoryPage.fromPayload(
        _pagePayload(posts: const [], hasMore: false, withCells: false),
      );
      expect(page.items, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, isNull);
      expect(page.sessionId, isNull);
    });

    test('has_more 为真却缺 next_offset 时拒收（游标不许合成）', () {
      expect(
        () => UgcStoryPage.fromPayload(
          _pagePayload(posts: [_post(id: '101')], hasMore: true),
        ),
        throwsFormatException,
      );
    });

    test('缺 data 时拒收', () {
      expect(
        () => UgcStoryPage.fromPayload(const {'code': 0}),
        throwsFormatException,
      );
    });

    test('post_id 为空的帖子不进列表', () {
      final page = UgcStoryPage.fromPayload(
        _pagePayload(
          posts: [_post(id: ''), _post(id: '103')],
          nextOffset: 5,
          hasMore: true,
          sessionId: 'sess-2',
        ),
      );
      expect(page.items.map((e) => e.postId), ['103']);
    });
  });

  group('UgcStoryDetail.fromPayload', () {
    Map<String, dynamic> detail({
      int status = 1,
      int privacy = 0,
      int truncateFlag = 0,
      int? truncateWordNum,
      String html = '<p>正文</p>',
    }) => {
      'code': 0,
      'data': {
        'post_id': '101',
        'title': '测试短篇',
        'relate_book_id': '7000000000000000001',
        'relate_item_id': '7000000000000000002',
        'html_content': html,
        'status': status,
        'ugc_privacy': privacy,
        'truncate_flag': truncateFlag,
        'truncate_word_num': ?truncateWordNum,
      },
    };

    test('完整可用', () {
      final d = UgcStoryDetail.fromPayload(detail());
      expect(d.availability, UgcStoryAvailability.available);
      expect(d.isTruncated, isFalse);
      expect(d.postId, '101');
    });

    test('截断标记与剩余字数任一出现都算试读', () {
      final byFlag = UgcStoryDetail.fromPayload(detail(truncateFlag: 1));
      expect(byFlag.isTruncated, isTrue);
      final byCount = UgcStoryDetail.fromPayload(detail(truncateWordNum: 800));
      expect(byCount.isTruncated, isTrue);
      expect(byCount.truncatedWordCount, 800);
    });

    test('状态非 1 或无正文为不可用，隐私非 0 为受限', () {
      expect(
        UgcStoryDetail.fromPayload(detail(status: 2)).availability,
        UgcStoryAvailability.unavailable,
      );
      expect(
        UgcStoryDetail.fromPayload(detail(html: '')).availability,
        UgcStoryAvailability.unavailable,
      );
      expect(
        UgcStoryDetail.fromPayload(detail(privacy: 1)).availability,
        UgcStoryAvailability.restricted,
      );
    });
  });

  group('ApiClient.ugcStories 游标契约（离线夹具全链）', () {
    test('首屏只带 offset，下一页原样带回上一页游标', () async {
      final requests = <Uri>[];
      final transport = MockClient((request) async {
        requests.add(request.url);
        final offset = request.url.queryParameters['offset'];
        final payload = offset == '0'
            ? _pagePayload(
                posts: [_post(id: '101')],
                nextOffset: 20,
                hasMore: true,
                sessionId: 'sess-1',
              )
            : _pagePayload(posts: [_post(id: '102')], hasMore: false);
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(transport.close);
      final api = ApiClient(client: transport, baseUrl: 'http://localhost:9000');

      final first = await api.ugcStories();
      expect(requests, hasLength(1));
      expect(requests.single.path, '/api/v1/recommend/ugc-stories');
      expect(requests.single.queryParameters['offset'], '0');
      expect(
        requests.single.queryParameters.containsKey('session_id'),
        isFalse,
        reason: '首屏不许合成 session_id',
      );
      expect(first.items.single.postId, '101');
      expect(first.hasMore, isTrue);

      final second = await api.ugcStories(
        offset: first.nextOffset!,
        sessionId: first.sessionId,
      );
      expect(requests, hasLength(2));
      expect(requests.last.queryParameters['offset'], '20');
      expect(requests.last.queryParameters['session_id'], 'sess-1');
      expect(second.items.single.postId, '102');
      expect(second.hasMore, isFalse);
    });

    test('负 offset 直接拒', () async {
      final transport = MockClient((_) async => http.Response('{}', 200));
      addTearDown(transport.close);
      final api = ApiClient(client: transport, baseUrl: 'http://localhost:9000');
      await expectLater(api.ugcStories(offset: -1), throwsArgumentError);
    });
  });

  group('ApiClient.ugcStoryDetail', () {
    test('走既有 novels 详情路，非法 postId 先拒', () async {
      final requests = <Uri>[];
      final transport = MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'post_id': '101',
              'title': '测试短篇',
              'relate_book_id': '7000000000000000001',
              'relate_item_id': '7000000000000000002',
              'html_content': '<p>正文</p>',
              'status': 1,
              'ugc_privacy': 0,
              'truncate_flag': 0,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(transport.close);
      final api = ApiClient(client: transport, baseUrl: 'http://localhost:9000');

      final detail = await api.ugcStoryDetail('101');
      expect(requests.single.path, '/api/v1/novels/101');
      expect(detail.availability, UgcStoryAvailability.available);

      await expectLater(api.ugcStoryDetail('abc'), throwsArgumentError);
      await expectLater(api.ugcStoryDetail(''), throwsArgumentError);
    });
  });
}
