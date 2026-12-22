// 32-task: serverda bor vozvrat qayta yuborilib "rad etildi" bo'lardi.
//
// Do'kondagi holat (Tiin Optom Kassa 6, 2026-12-22): AH13505 sotuvidan
// AH13528 vozvrati 11:35:41 da serverda bajarildi, lekin javob kassaga
// yetmadi (timeout) → chek `pending` qoldi → 11:49 da navbat uni qayta
// yubordi → server 400 "refund amount is greater than expected amount ...
// sold=4, already_refunded=4, requested=4" → kassa vozvratni "rad etildi"
// deb belgiladi, TG'ga FAIL ketdi. Serverda AH13505 dan faqat bitta vozvrat
// (AH13528) bor edi.
//
// Qoida (RefundUploadQueue + RefundServerLookup):
//   * navbat (`flush`, `checkServerFirst`) yuborishdan OLDIN serverdan
//     so'raydi — topilsa POST yo'q, `uploaded`;
//   * server rad etsa (4xx / 5xx-server tirik) — yana so'raladi, topilsa
//     `uploaded`, topilmasa avvalgidek `rejected`;
//   * so'rov xatosi / tushunarsiz javob — avvalgi tartib (hech qachon yomon
//     emas);
//   * moslik qat'iy: type=refund, aynan shu raqam, shu kassa, izohdagi asl
//     sotuv, summa yaqin.
//
// Server JSON shakli DEV'dan olingan (`api/v1/order?search=DT36`, 2026-12-22):
// vozvrat `type: "refund"`, `comment: "Refund made from DT35"`.
//
// "Navbat (ObjectBox)" guruhi `libobjectbox.dylib` kerak (loyiha ildizida),
// topilmasa SKIP. Mac'da:
//   cp build/macos/Build/Products/Debug/invan2.app/Contents/Frameworks/ObjectBox.framework/Versions/A/ObjectBox libobjectbox.dylib
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/changes/services/api/result_http_model.dart';
import 'package:invan2/changes/services/health/backend_health.dart';
import 'package:invan2/changes/services/receipt/refund_server_lookup.dart';
import 'package:invan2/changes/services/receipt/refund_upload_queue.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/my_objectbox/my_objectbox.dart';
import 'package:invan2/objectbox.g.dart' hide Box;

import 'support/provider_harness.dart';

const kCashbox = '53339591-bb2c-4a60-9244-73a0fe51aac1';
const kOtherCashbox = '06510d3c-2191-4c61-af96-98a6c3da0361';

ReceiptModel4 refundReceipt({
  String externalId = 'AH13528',
  String returnForCheck = 'AH13505',
  String cashboxId = kCashbox,
  double totalPrice = 3590437,
  bool uploaded = false,
  bool rejected = false,
}) =>
    ReceiptModel4(
      createdDate: '2026-12-21T12:19:49Z',
      orderId: '019b4123-sale-order-ah13505',
      cashboxId: cashboxId,
      externalId: externalId,
      orderType: 'refund',
      shopId: 'shop-1',
      userId: kUserId,
      discountVat: 0,
      discountID: '',
      newid: '',
      cashierId: kCashierId,
      cashierName: kCashierName,
      date: DateTime.now().millisecondsSinceEpoch,
      isRefund: true,
      totalPrice: totalPrice,
      uploaded: uploaded,
      rejected: rejected,
      clientName: '',
      clientPhone: '',
      clientId: '',
      supplierId: '',
      cashback: 0,
      sdacha: 0,
      returnForCheck: returnForCheck,
      posName: 'Kassa 6',
      isDonate: false,
      url: 'https://ofd.soliq.uz/check?t=T&r=2&c=1&s=1',
    );

/// `api/v1/order?search=` javobidagi bitta chek (DEV shakli, keraksiz
/// maydonlarsiz).
Map<String, dynamic> serverOrder({
  String type = 'refund',
  String externalId = 'AH13528',
  String comment = 'Refund made from AH13505',
  String cashboxId = kCashbox,
  num totalPrice = 3590437,
}) =>
    {
      'id': 'srv-$externalId-$type',
      'html_link': '',
      'type': type,
      'comment': comment,
      'external_id': externalId,
      'status': {'id': 's1', 'name': 'refunded'},
      'total_price': totalPrice,
      'discount': {'price': 0, 'value': 0, 'type': ''},
      'cashbox': {
        'id': cashboxId,
        'title': 'Kassa 6',
        'shop_id': 'shop-1',
        'company_id': 'c1',
      },
      'create_time': '2026-12-22T06:35:41.02359Z',
      'items': <dynamic>[],
      'pays': <dynamic>[],
    };

HttpResult searchAnswer(List<Map<String, dynamic>> data, {bool bytes = true}) {
  final String body = json.encode({'data': data, 'total': data.length});
  return HttpResult(
    statusCode: 200,
    isSuccess: true,
    result: '',
    reBytes: bytes ? utf8.encode(body) : body,
  );
}

HttpResult httpCode(int code, [String msg = 'msg']) => HttpResult(
      statusCode: code,
      isSuccess: code >= 200 && code < 300,
      result: msg,
      reBytes: '',
    );

const k400AlreadyRefunded =
    'rpc error: code = Unknown desc = failed to create order with refunded '
    'items: refund amount is greater than expected amount: '
    'order_item=032cd8bf-a96c-4288-b67f-26fd35cbb16b (Шоколад Milka Advent '
    'Calendar 90гр), sold=4, already_refunded=4, requested=4';

/// Haqiqiy serverga o'xshash soxta server: vozvrat 2-qadami bajarilsa
/// qoldiq kamayadi; javob "yo'qolishi" mumkin; qidiruv bajarilganlarni
/// qaytaradi.
class FakeRefundServer {
  final Set<String> applied = <String>{};
  int posts = 0;
  int searches = 0;

  /// Keyingi POST'da server bajaradi, lekin javob kassaga yetmaydi.
  bool loseNextResponse = false;

  Future<HttpResult> post(ReceiptModel4 r) async {
    posts++;
    if (applied.contains(r.externalId)) {
      return httpCode(400, k400AlreadyRefunded);
    }
    applied.add(r.externalId);
    if (loseNextResponse) {
      loseNextResponse = false;
      return httpCode(-1, 'Internet ulanmadi (Timeout)');
    }
    return httpCode(201, 'ok');
  }

  Future<HttpResult> search(String no) async {
    searches++;
    return searchAnswer([
      for (final e in applied)
        if (e.contains(no)) serverOrder(externalId: e),
    ]);
  }
}

Store? _tryOpenStore() {
  try {
    final dir = Directory.systemTemp.createTempSync('refund_on_server_obx');
    return Store(getObjectBoxModel(), directory: dir.path);
  } catch (_) {
    return null;
  }
}

void main() {
  setUpAll(() => setUpPosTestEnv('refund_already_on_server', withEmployee: false));
  tearDownAll(tearDownPosTestEnv);

  group('RefundServerLookup.matches — qat\'iy moslik', () {
    test('AH13528: aynan shu vozvrat → mos', () {
      expect(RefundServerLookup.matches(refundReceipt(), serverOrder()), isTrue);
    });

    test('shu raqamli SOTUV (type=sale) → mos emas', () {
      expect(
          RefundServerLookup.matches(
              refundReceipt(), serverOrder(type: 'sale', comment: '')),
          isFalse);
    });

    test('qidiruv "o\'z ichiga oladi": AH135280 → mos emas', () {
      expect(
          RefundServerLookup.matches(
              refundReceipt(), serverOrder(externalId: 'AH135280')),
          isFalse);
    });

    test('raqam katta-kichik harf farqi → mos', () {
      expect(
          RefundServerLookup.matches(
              refundReceipt(externalId: 'ah13528'), serverOrder()),
          isTrue);
    });

    test('boshqa kassa → mos emas', () {
      expect(
          RefundServerLookup.matches(
              refundReceipt(), serverOrder(cashboxId: kOtherCashbox)),
          isFalse);
    });

    test('kassa noma\'lum (bo\'sh) → kassa tekshirilmaydi', () {
      expect(
          RefundServerLookup.matches(
              refundReceipt(cashboxId: ''), serverOrder()),
          isTrue);
      expect(
          RefundServerLookup.matches(refundReceipt(), serverOrder(cashboxId: '')),
          isTrue);
    });

    test('izoh boshqa sotuvni ko\'rsatsa (raqam takrorlangan) → mos emas', () {
      expect(
          RefundServerLookup.matches(refundReceipt(),
              serverOrder(comment: 'Refund made from AH00007')),
          isFalse);
    });

    test('izoh bo\'sh yoki boshqa matn → izoh tekshirilmaydi', () {
      expect(RefundServerLookup.matches(refundReceipt(), serverOrder(comment: '')),
          isTrue);
      expect(
          RefundServerLookup.matches(
              refundReceipt(), serverOrder(comment: 'mijoz qaytardi')),
          isTrue);
    });

    test('summa: yaxlitlash farqi (1–2 so\'m) → mos; katta farq → mos emas', () {
      // AH13528: qatorlar yig'indisi 3 590 435.99, server/chek 3 590 437.
      expect(
          RefundServerLookup.matches(
              refundReceipt(totalPrice: 3590435.99), serverOrder()),
          isTrue);
      expect(
          RefundServerLookup.matches(
              refundReceipt(totalPrice: 24950), serverOrder()),
          isFalse);
      // Kichik summada ham 100 so'm chegarasi
      expect(
          RefundServerLookup.matches(refundReceipt(totalPrice: 86200),
              serverOrder(totalPrice: 86250)),
          isTrue);
      expect(
          RefundServerLookup.matches(refundReceipt(totalPrice: 86200),
              serverOrder(totalPrice: 96200)),
          isFalse);
    });

    test('summa matn ko\'rinishida kelsa ham o\'qiladi', () {
      final o = serverOrder()..['total_price'] = '3590437';
      expect(RefundServerLookup.matches(refundReceipt(), o), isTrue);
    });
  });

  group('RefundServerLookup.find — javobni o\'qish', () {
    tearDown(RefundServerLookup.resetForTest);

    test('topildi (bayt va matn ko\'rinishidagi javob)', () async {
      for (final bytes in [true, false]) {
        RefundServerLookup.search =
            (_) async => searchAnswer([serverOrder()], bytes: bytes);
        expect(await RefundServerLookup.find(refundReceipt()),
            RefundLookupResult.found);
      }
    });

    test('ro\'yxatda sotuv + boshqa vozvratlar, keyin shu vozvrat → topildi',
        () async {
      RefundServerLookup.search = (_) async => searchAnswer([
            serverOrder(type: 'sale', comment: ''),
            serverOrder(externalId: 'AH135280'),
            serverOrder(),
          ]);
      expect(await RefundServerLookup.find(refundReceipt()),
          RefundLookupResult.found);
    });

    test('bo\'sh ro\'yxat → notFound', () async {
      RefundServerLookup.search = (_) async => searchAnswer([]);
      expect(await RefundServerLookup.find(refundReceipt()),
          RefundLookupResult.notFound);
    });

    test('qidiruv shu raqam bilan chaqiriladi', () async {
      String? asked;
      RefundServerLookup.search = (no) async {
        asked = no;
        return searchAnswer([]);
      };
      await RefundServerLookup.find(refundReceipt(externalId: ' AH13528 '));
      expect(asked, 'AH13528');
    });

    test('raqam bo\'sh → unknown, so\'rov yo\'q', () async {
      var calls = 0;
      RefundServerLookup.search = (_) async {
        calls++;
        return searchAnswer([serverOrder()]);
      };
      expect(await RefundServerLookup.find(refundReceipt(externalId: '')),
          RefundLookupResult.unknown);
      expect(calls, 0);
    });

    for (final code in [-1, -2, BackendHealth.serverDownStatusCode, 401, 500]) {
      test('qidiruv xatosi ($code) → unknown', () async {
        RefundServerLookup.search = (_) async => httpCode(code);
        expect(await RefundServerLookup.find(refundReceipt()),
            RefundLookupResult.unknown);
      });
    }

    test('buzuq JSON / data ro\'yxat emas / istisno → unknown', () async {
      RefundServerLookup.search = (_) async => HttpResult(
          statusCode: 200, isSuccess: true, result: '', reBytes: '{buzuq');
      expect(await RefundServerLookup.find(refundReceipt()),
          RefundLookupResult.unknown);

      RefundServerLookup.search = (_) async => HttpResult(
          statusCode: 200,
          isSuccess: true,
          result: '',
          reBytes: json.encode({'data': {'x': 1}}));
      expect(await RefundServerLookup.find(refundReceipt()),
          RefundLookupResult.unknown);

      RefundServerLookup.search = (_) async => throw const SocketException('x');
      expect(await RefundServerLookup.find(refundReceipt()),
          RefundLookupResult.unknown);
    });
  });

  group('RefundUploadQueue.uploadOne — serverda bormi', () {
    late List<ReceiptModel4> persisted;
    late int posts;
    late int lookups;

    setUp(() {
      BackendHealth.reset();
      BackendHealth.autoProbe = false;
      BackendHealth.internetCheck = () async => true;
      BackendHealth.probeRequest = () async => true; // server tirik
      RefundUploadQueue.resetForTest();
      persisted = [];
      posts = 0;
      lookups = 0;
      RefundUploadQueue.persist = persisted.add;
    });

    tearDown(() {
      RefundUploadQueue.resetForTest();
      BackendHealth.reset();
      BackendHealth.autoProbe = true;
    });

    void answer(int code, [String msg = 'msg']) {
      RefundUploadQueue.sendRequest = (_) async {
        posts++;
        return httpCode(code, msg);
      };
    }

    void lookup(RefundLookupResult r) {
      RefundUploadQueue.findOnServer = (_) async {
        lookups++;
        return r;
      };
    }

    test('onlayn vozvrat (birinchi yuborish): 201 → oldindan qidiruv YO\'Q',
        () async {
      answer(201);
      lookup(RefundLookupResult.found);
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r, reason: 'return_bloc');
      expect(res.status, RefundUploadStatus.uploaded);
      expect(posts, 1);
      expect(lookups, 0, reason: 'muvaffaqiyatli yuborishda qidiruv kerak emas');
    });

    test('400 "already_refunded" + serverda bor → uploaded (rejected emas)',
        () async {
      answer(400, k400AlreadyRefunded);
      lookup(RefundLookupResult.found);
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r, reason: 'startup');
      expect(res.status, RefundUploadStatus.uploaded);
      expect(r.uploaded, isTrue);
      expect(r.rejected, isFalse);
      expect(persisted, [r]);
      expect(posts, 1);
      expect(lookups, 1);
    });

    test('rad etilgan chek qayta tekshirilsa (rejected=true) → bayroq tozalanadi',
        () async {
      answer(400, k400AlreadyRefunded);
      lookup(RefundLookupResult.found);
      final r = refundReceipt(rejected: true);
      final res = await RefundUploadQueue.uploadOne(r, reason: 'checks-refresh');
      expect(res.status, RefundUploadStatus.uploaded);
      expect(r.rejected, isFalse);
      expect(r.uploaded, isTrue);
    });

    for (final l in [RefundLookupResult.notFound, RefundLookupResult.unknown]) {
      test('400 + serverda ${l.name} → avvalgidek rejected', () async {
        answer(400, k400AlreadyRefunded);
        lookup(l);
        final r = refundReceipt();
        final res = await RefundUploadQueue.uploadOne(r, reason: 'startup');
        expect(res.status, RefundUploadStatus.rejected);
        expect(res.error, k400AlreadyRefunded);
        expect(r.rejected, isTrue);
        expect(r.uploaded, isFalse);
      });
    }

    test('qidiruv istisno tashlasa → yiqilmaydi, rejected', () async {
      answer(422, 'boshqa xato');
      RefundUploadQueue.findOnServer = (_) async => throw StateError('x');
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r, reason: 'startup');
      expect(res.status, RefundUploadStatus.rejected);
      expect(r.rejected, isTrue);
    });

    test('5xx, server o\'lgan → pending, qidiruv yo\'q, bayroqlar tegilmaydi',
        () async {
      answer(502, 'bad gateway');
      BackendHealth.probeRequest = () async => false;
      lookup(RefundLookupResult.found);
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r, reason: 'startup');
      expect(res.status, RefundUploadStatus.pending);
      expect(lookups, 0);
      expect(persisted, isEmpty);
    });

    test('timeout (-1) → pending, qidiruv yo\'q', () async {
      answer(-1, 'Internet ulanmadi (Timeout)');
      lookup(RefundLookupResult.found);
      final res =
          await RefundUploadQueue.uploadOne(refundReceipt(), reason: 'x');
      expect(res.status, RefundUploadStatus.pending);
      expect(lookups, 0);
    });

    test('checkServerFirst + serverda bor → POST YO\'Q, uploaded', () async {
      answer(400, k400AlreadyRefunded);
      lookup(RefundLookupResult.found);
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r,
          reason: 'network-success', checkServerFirst: true);
      expect(res.status, RefundUploadStatus.uploaded);
      expect(posts, 0, reason: '1-qadam ham takrorlanmasin');
      expect(r.uploaded, isTrue);
      expect(persisted, [r]);
    });

    for (final l in [RefundLookupResult.notFound, RefundLookupResult.unknown]) {
      test('checkServerFirst + ${l.name} → avvalgidek yuboriladi (201)',
          () async {
        answer(201);
        lookup(l);
        final r = refundReceipt();
        final res = await RefundUploadQueue.uploadOne(r,
            reason: 'network-success', checkServerFirst: true);
        expect(res.status, RefundUploadStatus.uploaded);
        expect(posts, 1);
        expect(lookups, 1);
      });
    }

    test('checkServerFirst + yo\'q + server o\'lgan (-3) → pending', () async {
      answer(BackendHealth.serverDownStatusCode, "Server bilan aloqa yo'q");
      lookup(RefundLookupResult.unknown);
      final r = refundReceipt();
      final res = await RefundUploadQueue.uploadOne(r,
          reason: 'startup', checkServerFirst: true);
      expect(res.status, RefundUploadStatus.pending);
      expect(persisted, isEmpty);
    });

    group('do\'kondagi holat (soxta server bilan)', () {
      late FakeRefundServer server;

      setUp(() {
        server = FakeRefundServer();
        RefundUploadQueue.sendRequest = server.post;
        // Haqiqiy moslik qoidasi soxta server javobi ustida.
        RefundServerLookup.search = server.search;
        RefundUploadQueue.findOnServer = RefundServerLookup.find;
      });

      tearDown(RefundServerLookup.resetForTest);

      test('javob yo\'qoldi → navbat qayta yubormaydi, server qoldig\'i bir marta',
          () async {
        final r = refundReceipt();

        // 11:35 — onlayn vozvrat: server bajardi, javob yetmadi.
        server.loseNextResponse = true;
        final first =
            await RefundUploadQueue.uploadOne(r, reason: 'return_bloc');
        expect(first.status, RefundUploadStatus.pending);
        expect(server.applied, {'AH13528'});
        expect(r.uploaded, isFalse);

        // 11:49 — navbat (startup / network-success / checks-refresh).
        final second = await RefundUploadQueue.uploadOne(r,
            reason: 'network-success', checkServerFirst: true);
        expect(second.status, RefundUploadStatus.uploaded);
        expect(r.uploaded, isTrue);
        expect(r.rejected, isFalse);
        expect(server.posts, 1, reason: 'ikkinchi POST bo\'lmadi');
        expect(server.applied.length, 1);
      });

      test('eski yo\'l (oldindan qidiruvsiz) ham 400 dan keyin uploaded',
          () async {
        final r = refundReceipt();
        server.loseNextResponse = true;
        await RefundUploadQueue.uploadOne(r, reason: 'return_bloc');
        final again = await RefundUploadQueue.uploadOne(r, reason: 'x');
        expect(again.status, RefundUploadStatus.uploaded);
        expect(server.posts, 2);
        expect(r.rejected, isFalse);
      });

      test('serverga hech yetmagan vozvrat → navbat oddiy yuboradi', () async {
        final r = refundReceipt(externalId: 'AH13600');
        final res = await RefundUploadQueue.uploadOne(r,
            reason: 'backend-recovered', checkServerFirst: true);
        expect(res.status, RefundUploadStatus.uploaded);
        expect(server.posts, 1);
        expect(server.applied, {'AH13600'});
      });

      test('raqam takrorlangan (boshqa sotuvning vozvrati serverda) → yuboriladi',
          () async {
        // Serverda AH13528 bor, lekin u AH00007 sotuvining vozvrati.
        RefundServerLookup.search = (_) async => searchAnswer(
            [serverOrder(comment: 'Refund made from AH00007')]);
        final r = refundReceipt();
        final res = await RefundUploadQueue.uploadOne(r,
            reason: 'startup', checkServerFirst: true);
        expect(res.status, RefundUploadStatus.uploaded);
        expect(server.posts, 1, reason: 'boshqa vozvrat — o\'zinikini yuboradi');
      });
    });
  });

  final Store? store = _tryOpenStore();

  group('Navbat (ObjectBox) — flush', skip: store == null
      ? 'ObjectBox kutubxonasi topilmadi (libobjectbox) — fayl boshidagi izohga qarang'
      : false, () {
    late int posts;
    late List<String> looked;

    setUpAll(() => MyObjectbox.saleStore = store!);
    tearDownAll(() => store?.close());

    setUp(() {
      MyObjectbox.saleStore.box<ReceiptModel4>().removeAll();
      BackendHealth.reset();
      BackendHealth.autoProbe = false;
      BackendHealth.internetCheck = () async => true;
      BackendHealth.probeRequest = () async => true;
      RefundUploadQueue.resetForTest(); // persist — haqiqiy ObjectBox
      posts = 0;
      looked = [];
      RefundUploadQueue.sendRequest = (_) async {
        posts++;
        return httpCode(201);
      };
    });

    tearDown(() {
      RefundUploadQueue.resetForTest();
      BackendHealth.reset();
      BackendHealth.autoProbe = true;
    });

    ReceiptModel4 stored(ReceiptModel4 r) {
      MyObjectbox.saleStore.box<ReceiptModel4>().put(r);
      return r;
    }

    ReceiptModel4 reload(ReceiptModel4 r) =>
        MyObjectbox.saleStore.box<ReceiptModel4>().get(r.id)!;

    void onServer(Set<String> numbers) {
      RefundUploadQueue.findOnServer = (r) async {
        looked.add(r.externalId);
        return numbers.contains(r.externalId)
            ? RefundLookupResult.found
            : RefundLookupResult.notFound;
      };
    }

    test('serverda bor → POST yo\'q, ObjectBox\'da uploaded=true', () async {
      final r = stored(refundReceipt());
      onServer({'AH13528'});
      await RefundUploadQueue.flush(reason: 'network-success');
      expect(posts, 0);
      expect(looked, ['AH13528']);
      expect(reload(r).uploaded, isTrue);
      expect(reload(r).rejected, isFalse);
      expect(RefundUploadQueue.pendingCount, 0);
    });

    test('aralash navbat: bori belgilanadi, yo\'g\'i yuboriladi', () async {
      final a = stored(refundReceipt(externalId: 'AH13528'));
      final b = stored(refundReceipt(
          externalId: 'AH13529', returnForCheck: 'AH13510', totalPrice: 24950));
      onServer({'AH13528'});
      await RefundUploadQueue.flush(reason: 'startup');
      expect(posts, 1);
      expect(looked, ['AH13528', 'AH13529']);
      expect(reload(a).uploaded, isTrue);
      expect(reload(b).uploaded, isTrue);
    });

    test('rad etilgan AH13528: avtomatik flush tegmaydi, "yangilash" tozalaydi',
        () async {
      final r = stored(refundReceipt(rejected: true));
      onServer({'AH13528'});

      await RefundUploadQueue.flush(reason: 'network-success');
      expect(looked, isEmpty, reason: 'rejected avtomatik navbatda emas');
      expect(reload(r).rejected, isTrue);

      await RefundUploadQueue.flush(
          reason: 'checks-refresh', includeRejected: true);
      expect(posts, 0);
      expect(reload(r).uploaded, isTrue);
      expect(reload(r).rejected, isFalse);
    });

    test('yuborilgan (uploaded) vozvratga tegilmaydi', () async {
      stored(refundReceipt(uploaded: true));
      onServer({'AH13528'});
      await RefundUploadQueue.flush(
          reason: 'checks-refresh', includeRejected: true);
      expect(looked, isEmpty);
      expect(posts, 0);
    });
  });
}
