// To'lov sahifasi ochiq turganda savat o'zgarmasligi (2026-11-18).
//
// Do'kondagi hodisa (2026-11-16 22:22, Tiin Optom, Kassa 7, 1.1.2+130):
// fiskal chekda 5 ta mahsulot (237 350), kartadan to'lov 187 900 → OFD
// §10.2.1 rad etdi. Farq aynan bitta qator (Kotex, 49 450) — u to'lov sahifasi
// ochilgandan KEYIN savatga tushgan.
//
// Mac DEV kassada takrorlandi: to'lov sahifasi → "Mijoz qidirish" oynasi →
// yopish → skaner holati `other` → `home` bo'lib qoladi → skanerlangan
// mahsulot savatga qo'shiladi, "Qoldi" eskicha; Backspace esa butun chekni
// bekor qiladi (bosh sahifaning Del tugmasi).
//
// Tuzatish: (1) to'lov sahifasidan ochilgan oyna yopilganda skaner `other`
// da qoladi (`statusOnClose`), bosh sahifadan ochilganda avvalgidek `home`;
// (2) `OrderingProvider4.isPaymentPageOpen` — ochiq paytda skaner savatga
// mahsulot qo'shmaydi.
//
// "Ochilishdan oldingi holatni tiklash" varianti Mac kassada YIQILDI: bosh
// sahifada chaqiruvchi yopilish bilan `home` qo'yadi, dispose esa animatsiyadan
// keyin `other` ni qaytarib, skanerni o'chirib qo'yardi — 2-test shuni mixlaydi.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/app_navigation.dart';
import 'package:invan2/changes/bloc/client_search/client_search_bloc.dart';
import 'package:invan2/changes/dialogs/client_search/components/search_field_of_client_search_dialog.dart';
import 'package:invan2/changes/domain/receipt/payment_cart_drift.dart';
import 'package:invan2/changes/models/organization_model.dart' show Payment;
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/utils/helpers/money_formatter.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/changes/singletons/discounts/discount_singleton.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/home/bloc/barcode_listener_bloc/bl_bloc.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';
import 'package:invan2/utils/helpers/size_config.dart';
import 'package:invan2/utils/l10n/app_localizations.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'support/provider_harness.dart';

const kShop = 'shop-1';
const kBarcode = '4604049103225';

ItemModel gel() {
  final m = ItemModel();
  m.id = 'gel-bimax';
  m.name = 'Gel BiMax Color 1.17 l';
  m.sku = '777';
  m.barcode = [kBarcode];
  m.mxikCode = '03402001043000000';
  m.packageCode = '1750009';
  m.isMarking = false;
  m.vat = Vat(percentage: 12);
  m.measurementUnit = MeasurementUnit(shortName: 'dona');
  m.shopPrices = ShopPrices(
    shID: ShID(shopId: kShop, shopPriceTiers: [
      ShopPriceTiers(minQuantity: 1, retailPrice: 77050),
    ]),
  );
  return m;
}

/// Mijoz qidirish maydonini ko'rsatish/yashirish mumkin bo'lgan oyna o'rnini
/// bosuvchi: `show` true bo'lsa maydon daraxtda (oyna ochiq), false — yopiq.
Future<void> pumpField(
  WidgetTester tester, {
  required BlBloc bl,
  required ClientBloc client,
  required bool show,
  BLStatus? statusOnClose,
}) async {
  await tester.pumpWidget(MultiBlocProvider(
    providers: [
      BlocProvider<BlBloc>.value(value: bl),
      BlocProvider<ClientBloc>.value(value: client),
    ],
    child: MaterialApp(
      locale: const Locale('uz'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(builder: (c) {
          SizeConfig().init(c);
          return show
              ? SearchFieldOfClientSearchDialog(statusOnClose: statusOnClose)
              : const SizedBox();
        }),
      ),
    ),
  ));
  // Maydon ochilganda VisibilityDetector → Future.delayed(zero) fokus so'raydi;
  // u maydon hali daraxtda turganda bajarilib bo'lsin (kassada oyna shunday
  // ochiq turadi — darhol yopilmaydi).
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> setScanner(WidgetTester tester, BlBloc bl, BLStatus status) async {
  bl.add(BlStatusChangedEvent(status: status, where: 'test'));
  bl.add(BlVisibilityChangedEvent(true));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('tolov_sahifasi_skaner_test');
    await Pref.setString(PrefKeys.storeId, kShop);
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });
  tearDownAll(tearDownPosTestEnv);

  setUp(() async {
    await Pref.setBool(PrefKeys.isRedDeleteActivated, false);
    await Pref.setBool(PrefKeys.autoGenerate, false);
    await HiveBoxes.getDiscounts().clear();
    DiscountSingleton.resetAll();
  });

  group('Mijoz qidirish oynasi yopilgandagi skaner holati', () {
    testWidgets(
        'to\'lov sahifasidan (other) ochilgan oyna yopilganda other qoladi '
        '— bosh sahifa skaneri yoqilmaydi', (tester) async {
      final bl = BlBloc();
      final client = ClientBloc();
      addTearDown(bl.close);
      addTearDown(client.close);

      await pumpField(tester, bl: bl, client: client, show: false);
      await setScanner(tester, bl, BLStatus.other); // to'lov sahifasi

      // ClientSearchDialogWithBloc(route: paymentScreen) shunday uzatadi.
      await pumpField(tester,
          bl: bl, client: client, show: true, statusOnClose: BLStatus.other);
      expect(bl.status, BLStatus.client, reason: 'oyna ochiq — mijoz skani');

      await pumpField(tester,
          bl: bl, client: client, show: false, statusOnClose: BLStatus.other);
      expect(bl.status, BLStatus.other,
          reason: 'avval doim home qo\'yilardi — skan savatga tushardi');
      expect(bl.isVisible, isTrue);
      await tester.pump(const Duration(seconds: 1)); // fokus taymerlari
    });

    testWidgets(
        'bosh sahifadan ochilgan oyna: chaqiruvchi home qo\'ygandan keyin '
        'kelgan dispose uni buzmaydi — skaner ishlaydi', (tester) async {
      final bl = BlBloc();
      final client = ClientBloc();
      addTearDown(bl.close);
      addTearDown(client.close);

      await pumpField(tester, bl: bl, client: client, show: false);
      // search_buttons.dart: oynadan oldin `other`.
      await setScanner(tester, bl, BLStatus.other);

      await pumpField(tester, bl: bl, client: client, show: true);
      expect(bl.status, BLStatus.client);

      // showDialog Future'i pop boshlanishida tugaydi → chaqiruvchi `home`
      // qo'yadi; maydon dispose'i esa undan KEYIN (animatsiyadan so'ng).
      await setScanner(tester, bl, BLStatus.home);
      await pumpField(tester, bl: bl, client: client, show: false);
      expect(bl.status, BLStatus.home);
      expect(bl.isVisible, isTrue);
      await tester.pump(const Duration(seconds: 1)); // fokus taymerlari
    });
  });

  group('To\'lov sahifasi ochiq — skaner savatga qo\'shmaydi', () {
    Future<GlobalKey<ScaffoldState>> pumpApp(WidgetTester tester) async {
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: AppNavigation.navigatorKey,
        locale: const Locale('uz'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            key: key,
            body: Builder(builder: (c) {
              SizeConfig().init(c);
              return const SizedBox();
            })),
      ));
      return key;
    }

    Future<void> scan(WidgetTester tester, OrderingProvider4 p,
        GlobalKey<ScaffoldState> key) async {
      p.onBarcodeScanned(kBarcode, key);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    int rows(OrderingProvider4 p) => p.getCurrentClient.orderedProducts
        .where((e) => !(e.isDeleted ?? false))
        .length;

    testWidgets('ochiq paytda skan e\'tiborsiz, yopilgach odatdagidek',
        (tester) async {
      final item = gel();
      ItemsSingleton.products = [item];
      ItemsSingleton.barcodeProducts = [item];
      final key = await pumpApp(tester);
      final p = freshProvider();

      expect(p.isPaymentPageOpen, isFalse);
      await scan(tester, p, key);
      expect(rows(p), 1, reason: 'bosh sahifada skan ishlaydi');

      p.setPaymentPageOpen(true);
      await scan(tester, p, key);
      expect(rows(p), 1,
          reason: 'to\'lov sahifasi ochiq — summa eskiradi, qator qo\'shilmaydi');
      expect(p.getCurrentClient.orderedProducts.single.value, 1,
          reason: 'mavjud qator miqdori ham oshmaydi');

      p.setPaymentPageOpen(false);
      await scan(tester, p, key);
      expect(p.getCurrentClient.orderedProducts.single.value, 2,
          reason: 'sahifa yopilgach skan yana ishlaydi');
    });
  });

  // 2026-11-24 00:48 Tiin Optom, Kassa 7 (1.1.2+130): fiskalda Чипсы 2 dona
  // (11 980) + Qurt 0.54 kg (37 795) = 49 775, to'lov naqd 43 000 + Other 785
  // = 43 785 = Чипсы 1 dona bilan jami. Farq 5 990 = bitta Чипсы → OFD §10.2.1.
  // Savat to'lov summasi olingandan KEYIN o'zgargan. Oxirgi to'siq:
  // "Yakunlash" savatni sahifa jami bilan solishtiradi.
  group("Yakunlash oldidan: savat o'zgargan bo'lsa summa yangilanadi", () {
    Future<GlobalKey<ScaffoldState>> pumpApp(WidgetTester tester) async {
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: AppNavigation.navigatorKey,
        locale: const Locale('uz'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            key: key,
            body: Builder(builder: (c) {
              SizeConfig().init(c);
              return const SizedBox();
            })),
      ));
      return key;
    }

    Future<void> scan(WidgetTester tester, OrderingProvider4 p,
        GlobalKey<ScaffoldState> key) async {
      p.onBarcodeScanned(kBarcode, key);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// `goToPaymentPage` dagi kabi sahifani ochadi va [cash] naqd kiritadi.
    void openPaymentPageAndPay(OrderingProvider4 p, double cash) {
      p.initPaymentPageValues(
        sixClientModel4: p.getCurrentClient,
        totalPrice:
            ItemsSingleton.getTotalPrice(p.getCurrentClient.orderedProducts),
        discountAmount: 0,
      );
      p.paymentsMap = {
        'cash': Payment(id: 'cash', name: 'CASH', value: cash),
      };
    }

    setUp(() async {
      await Pref.setBool(PrefKeys.isSendToTelegram, false);
    });

    testWidgets(
        "sahifa ochilgandan keyin qo'shilgan dona: fiskalga yuborilmaydi, "
        "Qoldi = shu dona", (tester) async {
      final item = gel();
      ItemsSingleton.products = [item];
      ItemsSingleton.barcodeProducts = [item];
      final key = await pumpApp(tester);
      final p = freshProvider();

      await scan(tester, p, key); // 1 dona → 77 050
      openPaymentPageAndPay(p, 77050);
      expect(p.getTotalPaymentPrice, 77050);

      // Eski xato yo'li (skaner bosh sahifaga qaytgan): yana 1 dona tushadi.
      await scan(tester, p, key);
      expect(p.getCurrentClient.orderedProducts.single.value, 2);

      final drift = p.resyncPaymentTotalIfCartChanged();
      expect(drift, 77050, reason: "farq = qo'shilgan dona narxi");
      expect(p.getTotalPaymentPrice, 154100, reason: 'jami savatga tenglandi');
      expect(p.getMustPay, 77050, reason: "kassir Qoldi'ni ko'radi");
      expect(p.getIsButtonEnabled, isFalse,
          reason: "to'lanmagan qism bor — yakunlab bo'lmaydi");

      // Ikkinchi bosish: endi mos, to'siq ishlamaydi.
      expect(p.resyncPaymentTotalIfCartChanged(), 0);
    });

    testWidgets("savat o'zgarmagan: to'siq ishlamaydi, hech narsa o'zgarmaydi",
        (tester) async {
      final item = gel();
      ItemsSingleton.products = [item];
      ItemsSingleton.barcodeProducts = [item];
      final key = await pumpApp(tester);
      final p = freshProvider();

      await scan(tester, p, key);
      await scan(tester, p, key); // 2 dona → 154 100
      openPaymentPageAndPay(p, 154100);
      final double mustPayBefore = p.getMustPay;

      expect(p.resyncPaymentTotalIfCartChanged(), 0);
      expect(p.getTotalPaymentPrice, 154100);
      expect(p.getMustPay, mustPayBefore, reason: 'hisobga tegilmaydi');
    });
  });

  group('PaymentCartDrift', () {
    ReceiptModelSoldItem4 row(double price, double value,
        {bool deleted = false}) {
      final r = ReceiptModelSoldItem4(
        inBox: 0,
        barcode: kBarcode,
        sku: 1,
        vatPercent: 12,
        vat: 0,
        mxik: '03402001043000000',
        tin: '',
        onlyPrice: price,
        realPrice: price,
        price: price,
        cost: 0,
        vatName: 'НДС 12%',
        createdTime: 0,
        value: value,
        productId: 'p$price',
        productName: 'x',
        sellerId: kCashierId,
        soldBy: kCashierId,
        singleDiscount: 0,
        ownerType: 1,
      );
      r.isDeleted = deleted;
      return r;
    }

    test("hodisa raqamlari: 5 990 × 2 + 69 990.74 × 0.54 vs 43 785", () {
      final cart = [row(5990, 2), row(69990.74, 0.54)];
      expect(ItemsSingleton.getTotalPrice(cart), 49775);
      expect(PaymentCartDrift.of(pageTotal: 43785, cart: cart), 5990);
    });

    test("o'chirilgan (red-delete) qator hisobga olinmaydi", () {
      final cart = [row(5990, 1), row(5990, 1, deleted: true)];
      expect(PaymentCartDrift.of(pageTotal: 5990, cart: cart), 0);
    });

    test('xabar: farq belgisi va formatlangan summa', () {
      final uz = PaymentCartDrift.message(
        drift: 5990,
        newTotal: 49775,
        isUz: true,
        format: MoneyFormatter.formatter.format,
      );
      expect(uz, contains('+5,990'));
      expect(uz, contains('49,775'));
      final ru = PaymentCartDrift.message(
        drift: -29990,
        newTotal: 237439,
        isUz: false,
        format: MoneyFormatter.formatter.format,
      );
      expect(ru, contains('−29,990'));
    });
  });
}
