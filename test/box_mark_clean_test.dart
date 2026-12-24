// Blok (guruh qadoq) KM tozalash — `MarkCleaner.forBox` va `_addBoxProduct`.
//
// Muammo (Tiin Optom, chek AH12785, 2026-12-01): dona KM skan vaqtida
// `scanTime` dan o'tadi, blok KM esa tozalanmasdi. Skaner GS ni yubormasa yoki
// `029` matni qilib yuborsa, kripto qism (`93` + 4 belgi) blok KM ga yopishib
// qolib, chekka (fiskal `Label`), serverga (`box_marking_names`) va Didox'ga
// 37 belgi bo'lib ketardi — soliq bunday kodni tanimaydi.
//
// Tekshiriladi:
//   A. `forBox` — skanerlarning uch xil GS shakli, qavsli kod, serial ichidagi
//      "93", kriptosiz kod, prefikslar.
//   B. Skaner → savat: blok qatoridagi `mark` toza; bir blok boshqa GS shakli
//      bilan qayta skanerlansa takror ushlanadi. Qavsli (HRI) skaner ham blokni
//      topadi (33-task, 2026-12-24).
//   C. Chek: fiskal `Label` va server `box_marking_names` toza; dona KM
//      o'zgarmagan.
//   D. Vozvrat: yangi (toza) va eski (kriptoli) cheklardagi blok KM topiladi.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/app_navigation.dart';
import 'package:invan2/changes/domain/marking/mark_cleaner.dart';
import 'package:invan2/changes/domain/receipt/refund_mark_split.dart';
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/changes/singletons/discounts/discount_singleton.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/singleton/receipt_singleton_4.dart';
import 'package:invan2/fiscal_service/model/fiscal_receipt_model.dart';
import 'package:invan2/fiscal_service/model/location/location.dart';
import 'package:invan2/fiscal_service/model/receipt_data_model.dart';
import 'package:invan2/fiscal_service/model/request_receipt_model.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';
import 'package:invan2/utils/helpers/size_config.dart';
import 'package:invan2/utils/l10n/app_localizations.dart';

import 'support/provider_harness.dart';

final gs = String.fromCharCode(0x1D);

// Sintetik kodlar — tuzilishi AH12785 dagilarniki bilan bir xil:
// 01 + GTIN14 + 21 + 13 belgili serial (+ 93 + 4 belgi kripto).
const kBoxEan = '4780000000017';
const kBoxGtin = '0$kBoxEan';
const kSerial1 = '7>9J+clmIdKV8';
const kSerial2 = '7;&VQ1sJ6>..X';
const kClean1 = '01${kBoxGtin}21$kSerial1'; // 31 belgi
const kClean2 = '01${kBoxGtin}21$kSerial2';

/// Skaner GS ni umuman yubormaydi (Tiin Optom, Kassa 5).
String glued(String clean, [String crypto = 'Dm1s']) => '${clean}93$crypto';

/// Skaner GS ni `029` matni qilib yuboradi (DEV, DT7 #125).
String text029(String clean, [String crypto = 'zdxZ']) =>
    '${clean}02993$crypto';

/// Skaner haqiqiy GS (0x1D) yuboradi.
String realGs(String clean, [String crypto = 'Ab9z']) =>
    '$clean${gs}93$crypto';

/// Skaner AI qavslarini qo'shadi (HRI): `(01)GTIN(21)serial(93)kripto`
/// (33-task, 2026-12-24). [clean] — `01`+GTIN14+`21`+serial.
String paren(String clean, [String crypto = 'Q5kV']) =>
    '(01)${clean.substring(2, 16)}(21)${clean.substring(18)}(93)$crypto';

const kShop = 'shop-1';
const kPid = 'blok-sok-id';
const kUnitMark = '0104780000000024215AbCdEfGhIjK'; // dona KM (toza)

ItemModel boxProduct() {
  final m = ItemModel();
  m.id = kPid;
  m.name = 'Sok 330ml';
  m.sku = '29810';
  m.barcode = ['4780000000024'];
  m.packageCode = '1395651';
  m.mxikCode = '02009001006035055';
  m.isMarking = true;
  m.vat = Vat(percentage: 12);
  m.measurementUnit = MeasurementUnit(shortName: 'шт');
  m.hasBoxBarcode = true;
  m.boxBarcode = kBoxEan;
  m.boxBarcodeQuantity = 18;
  m.shopPrices = ShopPrices(
    shID: ShID(shopId: kShop, shopPriceTiers: [
      ShopPriceTiers(minQuantity: 1, retailPrice: 6450),
    ]),
  );
  return m;
}

Future<BuildContext> appContext(WidgetTester tester) async {
  late BuildContext captured;
  await tester.pumpWidget(MaterialApp(
    navigatorKey: AppNavigation.navigatorKey,
    locale: const Locale('uz'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Builder(builder: (c) {
      captured = c;
      SizeConfig().init(c);
      return const SizedBox();
    })),
  ));
  return captured;
}

/// Skan + paydo bo'lgan dialogni ("Bu box allaqachon qo'shilgan!") yopish.
Future<void> scan(WidgetTester tester, OrderingProvider4 p, String code) async {
  p.onBarcodeScanned(code, GlobalKey<ScaffoldState>());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  for (final label in ['Ok', 'OK', 'Ок']) {
    final f = find.text(label);
    if (f.evaluate().isNotEmpty) {
      await tester.tap(f.first, warnIfMissed: false);
      await tester.pump();
      // Dialog "Ok" dan keyin 100 ms kutadi (Future.delayed).
      await tester.pump(const Duration(milliseconds: 300));
      break;
    }
  }
}

List<ReceiptModelSoldItem4> boxRows(OrderingProvider4 p) => p
    .getCurrentClient.orderedProducts
    .where((e) => e.saleType == 2 && !(e.isDeleted ?? false))
    .toList();

ReceiptModel4 receiptOf(List<ReceiptModelSoldItem4> rows) => ReceiptModel4(
      createdDate: '2026-12-01 12:00:00',
      orderId: 'order-1',
      cashboxId: 'cashbox-1',
      externalId: 'AH-TEST',
      orderType: 'sale',
      shopId: kShop,
      userId: 'user-1',
      discountVat: 0,
      discountID: '',
      newid: '',
      cashierId: 'cashier-1',
      cashierName: 'Kassir',
      date: DateTime.now().millisecondsSinceEpoch,
      isRefund: false,
      totalPrice: rows.fold<double>(0, (s, r) => s + r.price * r.value),
      uploaded: false,
      rejected: false,
      clientName: '',
      clientPhone: '',
      clientId: '',
      supplierId: '',
      cashback: 0,
      sdacha: 0,
      returnForCheck: '',
      posName: 'Test POS',
      isDonate: false,
      refundInfo: null,
    )
      ..soldItemList.addAll(rows)
      ..payment.add(ReceiptModelPaymentType4(
          name: 'CASH',
          payId: 'cash',
          value: rows.fold<double>(0, (s, r) => s + r.price * r.value)));

/// Fiskal modulga aynan ketadigan JSON (`fiscal_wire_format_test` zanjiri).
Map<String, dynamic> wireJson(ReceiptModel4 receipt) {
  final ofdBody = ReceiptSingleton4.saleOnOFD(receipt);
  final fiscal = FiscalReceiptModel.fromRequest(
    RequestSaleModel.fromJson(ofdBody),
    ReceiptDataModel(
      factoryID: 'UZ000000000MOCK',
      terminalID: 'MOCK00000001',
      location: Location(latitude: 41.3, longitude: 69.2),
    ),
    DateTime(2026, 12, 1, 12),
    ExtraInfo(
      carNumber: '',
      phoneNumber: '',
      cardType: 0,
      pinfl: '',
      tin: '',
      qrPaymentID: '',
      qrPaymentProvider: 0,
      cardNumber: '',
      pptId: '',
      cashedOutFromCard: 0,
    ),
  );
  return jsonDecode(jsonEncode(fiscal.toJson())) as Map<String, dynamic>;
}

void main() {
  // ===================================================================
  // A. MarkCleaner.forBox — sof funksiya
  // ===================================================================
  group('A. forBox — skaner GS shakllari', () {
    test('GS yo\'q (yopishgan kripto) → 31 belgi, kripto kesiladi', () {
      expect(glued(kClean1).length, 37);
      expect(MarkCleaner.forBox(glued(kClean1)), kClean1);
      expect(MarkCleaner.forBox(glued(kClean2, 'B6MD')), kClean2);
    });

    test('GS `029` matni → `029` ham, kripto ham kesiladi', () {
      expect(MarkCleaner.forBox(text029(kClean1)), kClean1);
      // DEV'dagi haqiqiy blok KM (refund_marking_test kRealBox1) shakli.
      expect(
        MarkCleaner.forBox('0114780101733764217DtZ53Oi"RYhH02993zdxZ'),
        '0114780101733764217DtZ53Oi"RYhH',
      );
    });

    test('haqiqiy GS (0x1D) → aniq marker bo\'yicha kesiladi', () {
      expect(MarkCleaner.forBox(realGs(kClean1)), kClean1);
    });

    test('qavsli shakl (01)(21)(93) → qavslar va kripto olinadi', () {
      expect(
        MarkCleaner.forBox('(01)$kBoxGtin(21)$kSerial1(93)Dm1s'),
        kClean1,
      );
    });

    test(
        'qavsli shakl, do\'kondagi haqiqiy kodlar (33-task) — serialdagi '
        '`(`, `)`, `-`, `"` saqlanadi', () {
      const real = {
        '(01)14780016371310(21)7z0J,AGo;Jgg;(93)4wa/':
            '0114780016371310217z0J,AGo;Jgg;',
        '(01)14780016370894(21)7kFi&qOguOj(p(93)DJfy':
            '0114780016370894217kFi&qOguOj(p',
        '(01)14780016371310(21)7tLY!-lk7O+)X(93)Q5kV':
            '0114780016371310217tLY!-lk7O+)X',
        '(01)14780016370887(21)7lr=z6fycj\'f;(93)7Slk':
            '0114780016370887217lr=z6fycj\'f;',
        '(01)14780016370894(21)7oqC%ldh"T-VH(93)8UgK':
            '0114780016370894217oqC%ldh"T-VH',
      };
      for (final c in real.entries) {
        expect(MarkCleaner.forBox(c.key), c.value, reason: c.key);
        expect(c.value.length, 31, reason: c.key);
      }
      // Boshqa skanerdagi o'sha blok (GS yo'q) — aynan bir xil kod.
      expect(MarkCleaner.forBox('0114780016370894217oqC%ldh"T-VH938UgK'),
          '0114780016370894217oqC%ldh"T-VH');
    });

    test('paren() yordamchisi qavsli shaklni to\'g\'ri quradi', () {
      expect(paren(kClean1, 'Dm1s'), '(01)$kBoxGtin(21)$kSerial1(93)Dm1s');
    });

    test('skaner prefikslari (`-` FNC1, AIM `]d2`) olib tashlanadi', () {
      expect(MarkCleaner.forBox(']d2${glued(kClean1)}'), kClean1);
      expect(MarkCleaner.forBox('-$kClean1-93Dm1s'), kClean1);
    });

    test('bo\'shliq va boshqaruv belgilari tozalanadi', () {
      expect(MarkCleaner.forBox('  ${glued(kClean1)}\n'), kClean1);
      expect(MarkCleaner.forBox('${glued(kClean1)}\r'), kClean1);
    });
  });

  group('A. forBox — serialni buzmaslik', () {
    test('serial ichida "93" bor, kripto yopishgan → serial SAQLANADI', () {
      const serial = 'AB93CDEFGH93K';
      const clean = '01${kBoxGtin}21$serial';
      expect(MarkCleaner.forBox(glued(clean, 'wxyz')), clean);
      // Taqqoslash: dona yo'lidagi `scanTime` birinchi "93" da kesib qo'yadi.
      expect(MarkCleaner.scanTime(glued(clean, 'wxyz')), '01${kBoxGtin}21AB');
    });

    test('serial ichida "029" bor → faqat oxiridagi ajratuvchi kesiladi', () {
      const serial = 'A029BCDEFGHIJ';
      const clean = '01${kBoxGtin}21$serial';
      expect(MarkCleaner.forBox(text029(clean)), clean);
      expect(MarkCleaner.forBox(glued(clean)), clean);
    });

    test('kriptosiz kod (testlardagi kabi) o\'zgarmaydi', () {
      const plain = '01${kBoxGtin}21S000001';
      expect(MarkCleaner.forBox(plain), plain);
    });

    test('allaqachon toza kod qayta tozalansa o\'zgarmaydi', () {
      expect(MarkCleaner.forBox(kClean1), kClean1);
      expect(MarkCleaner.forBox(MarkCleaner.forBox(glued(kClean1))), kClean1);
    });

    test('bo\'sh satr → bo\'sh', () {
      expect(MarkCleaner.forBox(''), '');
      expect(MarkCleaner.forBox('   '), '   ');
    });

    test('forFiscal toza blok KM ga tegmaydi', () {
      expect(MarkCleaner.forFiscal(MarkCleaner.forBox(glued(kClean1))),
          kClean1);
    });
  });

  // ===================================================================
  // B–C. Skaner → savat → chek (fiskal Label, server box_marking_names)
  // ===================================================================
  group('B. Skaner → savat', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await setUpPosTestEnv('box_mark_clean_test');
      await Pref.setString(PrefKeys.storeId, kShop);
    });
    tearDownAll(tearDownPosTestEnv);

    setUp(() async {
      await Pref.setBool(PrefKeys.markCheckWithOfd, true);
      await Pref.setBool(PrefKeys.isRedDeleteActivated, false);
      await HiveBoxes.getDiscounts().clear();
      DiscountSingleton.resetAll();
      final m = boxProduct();
      ItemsSingleton.products = [m];
      ItemsSingleton.barcodeProducts = [m];
    });

    for (final c in <String, String Function(String)>{
      'GS yo\'q': (s) => glued(s),
      '`029`': (s) => text029(s),
      'haqiqiy GS': (s) => realGs(s),
    }.entries) {
      testWidgets('${c.key}: blok qatoridagi mark toza (31 belgi)',
          (tester) async {
        await appContext(tester);
        final p = freshProvider();
        await scan(tester, p, c.value(kClean1));

        final rows = boxRows(p);
        expect(rows, hasLength(1));
        expect(rows.single.mark, kClean1);
        expect(rows.single.mark!.length, 31);
        expect(rows.single.boxValue, 18);
      });
    }

    // 33-task (2026-12-24): AI qavslarini qo'shadigan skaner — blok
    // "topilmadi" bo'lardi (`findBoxProduct` faqat `01` bilan boshlangan
    // kodni tekshirardi).
    testWidgets('qavsli (HRI) skaner: blok topiladi, mark toza (31 belgi)',
        (tester) async {
      await appContext(tester);
      final p = freshProvider();
      await scan(tester, p, paren(kClean1));

      final rows = boxRows(p);
      expect(rows, hasLength(1));
      expect(rows.single.productId, kPid);
      expect(rows.single.mark, kClean1);
      expect(rows.single.mark!.length, 31);
      expect(rows.single.boxValue, 18);
      expect(rows.single.boxQuantity, 1);
      // Dona qatori qo'shilmagan — blok dona mahsulot sifatida ketmadi.
      expect(
          p.getCurrentClient.orderedProducts
              .where((e) => !(e.isDeleted ?? false)),
          hasLength(1));
    });

    testWidgets(
        'bir blok avval qavsli, keyin qavssiz skanerlansa — takror '
        '(ikki skaner bitta kodga tushadi)', (tester) async {
      await appContext(tester);
      final p = freshProvider();
      await scan(tester, p, paren(kClean1));
      await scan(tester, p, glued(kClean1));
      await scan(tester, p, realGs(kClean1));
      await scan(tester, p, paren(kClean1, 'Zz99'));

      expect(boxRows(p), hasLength(1));
      expect(boxRows(p).single.mark, kClean1);
      expect(boxRows(p).single.boxQuantity, 1);
    });

    testWidgets('qavsli ikki xil blok → ikki qator, boxQuantity 2',
        (tester) async {
      await appContext(tester);
      final p = freshProvider();
      await scan(tester, p, paren(kClean1));
      await scan(tester, p, paren(kClean2, 'RF0a'));

      final rows = boxRows(p);
      expect(rows, hasLength(2));
      expect(rows.map((e) => e.mark).toSet(), {kClean1, kClean2});
      expect(rows.every((e) => e.boxQuantity == 2), isTrue);
    });

    testWidgets(
        'bir blok boshqa GS shakli bilan qayta skanerlansa — takror, '
        'qator qo\'shilmaydi', (tester) async {
      await appContext(tester);
      final p = freshProvider();
      await scan(tester, p, glued(kClean1));
      await scan(tester, p, text029(kClean1));
      await scan(tester, p, realGs(kClean1));
      await scan(tester, p, glued(kClean1));

      expect(boxRows(p), hasLength(1));
      expect(boxRows(p).single.boxQuantity, 1);
    });

    testWidgets('ikki xil blok → ikki qator, boxQuantity 2, ikkalasi toza',
        (tester) async {
      await appContext(tester);
      final p = freshProvider();
      await scan(tester, p, glued(kClean1));
      await scan(tester, p, text029(kClean2, 'B6MD'));

      final rows = boxRows(p);
      expect(rows, hasLength(2));
      expect(rows.map((e) => e.mark).toSet(), {kClean1, kClean2});
      expect(rows.every((e) => e.boxQuantity == 2), isTrue);
    });

    testWidgets(
        'C. AH12785 shakli: 3 blok + 15 dona → fiskal Label va server '
        'box_marking_names toza', (tester) async {
      await appContext(tester);
      final p = freshProvider();
      final serials = ['7>9J+clmIdKV8', '7;&VQ1sJ6>..X', '7:&w/ib1dI8&p'];
      for (final s in serials) {
        await scan(tester, p, glued('01${kBoxGtin}21$s'));
      }
      expect(boxRows(p), hasLength(3));

      // 15 dona — markirovka dialogidan keyingi qatorlar (dona KM toza).
      final units = [
        for (var i = 0; i < 15; i++)
          makeSoldItem(
            productId: kPid,
            price: 6450,
            value: 1,
            marking: true,
            mark: '0104780000000024215Unit${i.toString().padLeft(5, '0')}',
          ),
      ];
      final rows = [...boxRows(p), ...units];

      // Fiskal: har blok o'z pozitsiyasi, Label = toza 31 belgi.
      final wire = wireJson(receiptOf(rows));
      final items = (wire['params']['Receipt']['Items'] as List).cast<Map>();
      final boxLabels = items
          .where((it) => (it['Label'] as String).startsWith('01$kBoxGtin'))
          .map((it) => it['Label'] as String)
          .toList();
      expect(boxLabels, hasLength(3));
      for (final l in boxLabels) {
        expect(l.length, 31, reason: l);
        expect(RegExp(r'93.{4}$').hasMatch(l.substring(29)), isFalse);
      }

      // Server: konsolidatsiyadan keyin bitta qator, 69 dona, 3 blok KM.
      final merged = ReceiptSingleton4.consolidateSoldItems(receiptOf(rows));
      final json = merged.soldItemList.single.toJson();
      final boxNames = (json['box_marking_names'] as List).cast<String>();
      final unitNames = (json['marking_names'] as List).cast<String>();
      // Yangi blok savat boshiga qo'shiladi — tartib muhim emas.
      expect(boxNames, unorderedEquals([
        for (final s in serials) '01${kBoxGtin}21$s',
      ]));
      expect(boxNames.every((k) => k.length == 31), isTrue);
      expect(unitNames, hasLength(15));
      expect(json['box_quantity'], 3);
      expect(json['box_value'], 18);
      // API "token" soni: 3 blok + 15 dona = 18 (server 69 donaga yoyadi).
      expect(json['value'], 18);
    });
  });

  // ===================================================================
  // D. Vozvrat: yangi va eski cheklardagi blok KM
  // ===================================================================
  group('D. Vozvrat skaneri', () {
    for (final c in <String, String>{
      'GS yo\'q': glued(kClean1),
      '`029`': text029(kClean1),
      'haqiqiy GS': realGs(kClean1),
    }.entries) {
      test('${c.key}: YANGI chek (toza blok KM) topiladi', () {
        final result = RefundMarkScan.check(
          candidates: RefundMarkScan.candidates(c.value),
          isBlockRow: true,
          pool: const [kClean1],
        );
        expect(result, RefundScanResult.matched);
      });
    }

    test('ESKI chek (kripto bilan saqlangan, GS yo\'q) ham topiladi', () {
      final old = glued(kClean1);
      expect(
        RefundMarkScan.check(
          candidates: RefundMarkScan.candidates(old),
          isBlockRow: true,
          pool: [old],
        ),
        RefundScanResult.matched,
      );
      expect(
        RefundMarkScan.matchIn(RefundMarkScan.candidates(old), [old]),
        old,
        reason: 'serverga sotuvdagi (eski) shakl qaytadi',
      );
    });

    test('ESKI chek (`029` bilan saqlangan) ham topiladi', () {
      const old = '0114780101733764217DtZ53Oi"RYhH02993zdxZ';
      expect(
        RefundMarkScan.matchIn(RefundMarkScan.candidates(old), const [old]),
        old,
      );
    });

    test('blok KM dona qatoriga skanerlansa — boxMarkOnUnitRow', () {
      expect(
        RefundMarkScan.check(
          candidates: RefundMarkScan.candidates(glued(kClean1)),
          isBlockRow: false,
          pool: const [kUnitMark],
          otherKindPool: const [kClean1],
        ),
        RefundScanResult.boxMarkOnUnitRow,
      );
    });
  });
}
