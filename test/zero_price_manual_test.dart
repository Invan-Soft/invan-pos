// 30-task: narxi 0 mahsulot — kassir narx yozib savatga qo'shadi.
//
// Ilgari narxi 0 mahsulot savatga umuman qo'shilmasdi ("narxi hali
// belgilanmagan"). Endi o'sha oynada narx maydoni bor. Narx yozish uchun
// OPD'dagi asl narx tahriri ruxsati (`editPrice`) kerak: kassirda bo'lmasa
// PIN so'raladi, PIN egasida ham `editPrice` bo'lishi shart.
//
// Testlar haqiqiy oyna ustida (raqam tugmalari, Qo'shish, PIN maydoni).
// Hujjat: docs/sessions/2026-12-10-nol-narx-qolda-narx.md
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/app_navigation.dart';
import 'package:invan2/changes/dialogs/markirovka_dialog.dart';
import 'package:invan2/changes/dialogs/zero_price_entry_dialog.dart';
import 'package:invan2/changes/domain/cart/zero_price_rules.dart';
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/changes/singletons/discounts/discount_singleton.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/features/get_discounts/model/discounts_response.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/singleton/receipt_singleton_4.dart';
import 'package:invan2/features/home/bloc/barcode_listener_bloc/bl_bloc.dart';
import 'package:invan2/features/home/features/operation_on_product/delete_item/input_alert_dialog.dart';
import 'package:invan2/features/home/features/operation_on_product/operation_on_product.dart';
import 'package:invan2/features/home/features/operation_on_product/operation_on_product_dialog.dart';
import 'package:invan2/features/lock/lock/view/lock_number_button.dart';
import 'package:invan2/fiscal_service/model/fiscal_receipt_model.dart';
import 'package:invan2/fiscal_service/model/location/location.dart';
import 'package:invan2/fiscal_service/model/receipt_data_model.dart';
import 'package:invan2/fiscal_service/model/request_receipt_model.dart';
import 'package:invan2/changes/domain/receipt/receipt_vat.dart';
import 'package:invan2/utils/utils.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'support/provider_harness.dart';

const kShop = 'shop-1';
const kZeroId = 'nol-narx-id';
const kZeroBarcode = '4780000000017';
const kPricedId = 'narxli-id';

const kManagerPin = '7777'; // editPrice bor
const kNoRightsPin = '8888'; // hech qanday ruxsat yo'q
const kDeleteOnlyPin = '6666'; // faqat deletePrice — narx yozishga yetmaydi

// Markirovka (km_direct_scan_e2e_test dagi Fanta bilan bir xil GTIN).
const kMarkBarcode = '049000033939';
const kGs = '\x1D';
const kKm1 = '0100049000033939217MG7fVVkzf5Y?${kGs}93abcd';
const kKm2 = '0100049000033939217/VG5xQ2pLm8a${kGs}93Wz1k';
const kKm1Clean = '0100049000033939217MG7fVVkzf5Y?';
const kKm2Clean = '0100049000033939217/VG5xQ2pLm8a';

ItemModel product({
  String id = kZeroId,
  String name = 'Non (narxsiz)',
  List<String> barcodes = const [kZeroBarcode],
  num price = 0,
  bool kg = false,
  bool? isMarking,
  String? mxik,
}) {
  final m = ItemModel();
  m.id = id;
  m.name = name;
  m.sku = '777';
  m.barcode = barcodes;
  m.isMarking = isMarking;
  m.mxikCode = mxik;
  m.packageCode = mxik == null ? null : '1501234';
  m.vat = Vat(percentage: 12);
  m.measurementUnit = MeasurementUnit(shortName: kg ? 'kg' : 'dona');
  m.shopPrices = ShopPrices(
    shID: ShID(shopId: kShop, shopPriceTiers: [
      ShopPriceTiers(minQuantity: 1, retailPrice: price),
    ]),
  );
  return m;
}


const kMxik = '01234567890123456';

// Diskont tizimidagi qat'iy GUIDlar (discount_apply_test bilan bir xil).
const gGroupProduct = '22e778e1-e562-4649-b47e-b720a28d831c';
const gTypePercentage = 'e908c52f-4c6f-46d8-b765-16e074425cd9';

/// Barcha mahsulotlarga 10% avto-diskont.
DiscountItem allProducts10() => DiscountItem(
      name: 'Hammasiga 10%',
      displayName: 'Hammasiga 10%',
      discountGroupType: DiscountGroupType(id: gGroupProduct),
      discountType: DiscountType(id: gTypePercentage),
      discountValue: 10,
      isExpirable: false,
      isAllProducts: true,
      productIds: [],
      isForAllClients: true,
      customerGroups: [],
      shopIds: [ShopIds(id: kShop)],
    );

/// Savatdan sotuv cheki (to'lov naqd, chek jami bilan).
ReceiptModel4 receiptOf(List<ReceiptModelSoldItem4> rows) {
  double total = 0;
  for (final r in rows) {
    total += r.price * r.value;
  }
  final r = ReceiptModel4(
    createdDate: '2026-12-10 12:00:00',
    orderId: 'order-1',
    cashboxId: 'cashbox-1',
    externalId: 'DN-1',
    orderType: 'sale',
    shopId: kShop,
    userId: kUserId,
    discountVat: 0,
    discountID: '',
    newid: '',
    cashierId: kCashierId,
    cashierName: kCashierName,
    date: DateTime.now().millisecondsSinceEpoch,
    isRefund: false,
    totalPrice: total,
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
  );
  r.soldItemList.addAll(rows);
  r.payment.add(
      ReceiptModelPaymentType4(name: 'CASH', payId: 'pay-cash', value: total));
  return r;
}

/// Fiskal modulga ketadigan JSON (receipt_vat_test bilan bir xil zanjir).
Map<String, dynamic> fiscalWireOf(ReceiptModel4 receipt) {
  final model = RequestSaleModel.fromJson(ReceiptSingleton4.saleOnOFD(receipt));
  final fiscal = FiscalReceiptModel.fromRequest(
    model,
    ReceiptDataModel(
      factoryID: 'UZ000000000MOCK',
      terminalID: 'MOCK00000001',
      location: Location(latitude: 41.311081, longitude: 69.240562),
    ),
    DateTime(2026, 12, 10, 12, 0, 0),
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

List<Map<String, dynamic>> fiscalItems(Map<String, dynamic> w) =>
    ((w['params']['Receipt'] as Map<String, dynamic>)['Items'] as List)
        .cast<Map<String, dynamic>>();

ItemModel markedZero() => product(
      name: 'Ichimlik (narxsiz, markirovka)',
      barcodes: const [kMarkBarcode],
      isMarking: true,
      mxik: '02202001001000000',
    );

/// Katalog: skaner `barcodeProducts` dan faqat narxi bor mahsulotni qidiradi,
/// narxi 0 esa `findZeroPriceProduct` orqali (do'kondagi kabi).
void useCatalog(List<ItemModel> items) {
  ItemsSingleton.products = items;
  ItemsSingleton.barcodeProducts = items
      .where((e) =>
          (e.barcode?.isNotEmpty ?? false) &&
          ItemsSingleton.onePrice(e.shopPrices) > 0)
      .toList();
}

Future<void> setEmployees({bool cashierCanEdit = false}) async {
  final box = HiveBoxes.getEmployees();
  await box.clear();
  await box.add(Employee(
    user:
        EmployeeUser(id: kCashierId, firstName: kCashierName, passCode: '1111'),
    access: EmployeeAccess(deletePrice: false, editPrice: cashierCanEdit),
  ));
  await box.add(Employee(
    user: EmployeeUser(id: 'rahbar-1', firstName: 'Rahbar', passCode: kManagerPin),
    access: EmployeeAccess(deletePrice: true, editPrice: true),
  ));
  await box.add(Employee(
    user: EmployeeUser(id: 'kassir-2', firstName: 'Kassir', passCode: kNoRightsPin),
    access: EmployeeAccess(deletePrice: false, editPrice: false),
  ));
  await box.add(Employee(
    user: EmployeeUser(
        id: 'kassir-3', firstName: 'Ochiruvchi', passCode: kDeleteOnlyPin),
    access: EmployeeAccess(deletePrice: true, editPrice: false),
  ));
}

class Host {
  Host(this.tester, this.p);

  final WidgetTester tester;
  final OrderingProvider4 p;
  final scaffoldKey = GlobalKey<ScaffoldState>();
  late BuildContext ctx;
  Locale locale = const Locale('uz');

  List<ReceiptModelSoldItem4> get rows => p.getCurrentClient.orderedProducts
      .where((e) => !(e.isDeleted ?? false))
      .toList();

  Finder get priceDialog => find.byType(ZeroPriceEntryDialog);

  Finder get pinDialog => find.byType(InputAlertDialog);

  BlBloc get bl => BlocProvider.of<BlBloc>(ctx);

  Future<void> pump() async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<OrderingProvider4>.value(value: p),
          BlocProvider<BlBloc>(create: (_) => BlBloc()),
        ],
        child: MaterialApp(
          navigatorKey: AppNavigation.navigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          home: Scaffold(
            key: scaffoldKey,
            body: Builder(builder: (c) {
              SizeConfig().init(c);
              ctx = c;
              return const SizedBox.expand();
            }),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> add(ItemModel item, {double value = 1}) async {
    p.addProduct(value: value, product: item, where: 'test', context: ctx);
    await settle();
  }

  Future<void> scan(String code) async {
    p.onBarcodeScanned(code, scaffoldKey);
    await settle();
  }

  /// Oynadagi raqam tugmalari bilan narx terish.
  Future<void> typeOnPad(String digits) async {
    for (final d in digits.split('')) {
      await tester.tap(find.byKey(Key('zero_price_key_$d')));
      await tester.pump();
    }
  }

  Future<void> backspaceOnPad() async {
    await tester.tap(find.byKey(const Key('zero_price_key_⌫')));
    await tester.pump();
  }

  String get fieldText => tester
      .widget<TextField>(find.byKey(const Key('zero_price_input')))
      .controller!
      .text;

  bool get confirmEnabled {
    final btn = tester.widget<MaterialButton>(find.descendant(
        of: find.byKey(const Key('zero_price_confirm')),
        matching: find.byType(MaterialButton)));
    return btn.onPressed != null;
  }

  Future<void> confirm() async {
    await tester.tap(find.byKey(const Key('zero_price_confirm')));
    await settle();
  }

  Future<void> cancel() async {
    await tester.tap(find.byKey(const Key('zero_price_cancel')));
    await settle();
  }

  Future<void> enterPin(String pin) async {
    await tester.enterText(
        find.descendant(of: pinDialog, matching: find.byType(TextField)), pin);
    await settle();
  }

  /// PIN oynasini tashqariga bosib yopish (rad etish).
  Future<void> refusePin() async {
    await tester.tapAt(const Offset(5, 5));
    await settle();
  }
}

Future<Host> host(WidgetTester t) async {
  final h = Host(t, freshProvider());
  await h.pump();
  return h;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('zero_price_manual', withEmployee: false);
    await Pref.setString(PrefKeys.storeId, kShop);
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });
  tearDownAll(tearDownPosTestEnv);

  // testWidgets ichida Hive IO kutilsa osilib qoladi — sozlash shu yerda.
  setUp(() async {
    useCatalog([product(), product(id: kPricedId, name: 'Pepsi', barcodes: ['4780000000024'], price: 9000)]);
    await Pref.setBool(PrefKeys.markCheckWithOfd, false);
    await Pref.setBool(PrefKeys.sellProductsWithMarking, true);
    await Pref.setBool('validation_onkm', false);
    await Pref.setBool(PrefKeys.isRedDeleteActivated, false);
    await HiveBoxes.getDiscounts().clear();
    DiscountSingleton.resetAll();
    await setEmployees();
  });

  group('ZeroPriceRules (sof qoidalar)', () {
    test('ruxsat: faqat editPrice', () {
      expect(ZeroPriceRules.canSetPrice(null), isFalse);
      expect(ZeroPriceRules.canSetPrice(Employee()), isFalse);
      expect(
          ZeroPriceRules.canSetPrice(
              Employee(access: EmployeeAccess(editPrice: true))),
          isTrue);
      expect(
          ZeroPriceRules.canSetPrice(Employee(
              access: EmployeeAccess(editPrice: false, deletePrice: true))),
          isFalse,
          reason: 'o\'chirish ruxsati narx yozishga yetmaydi');
    });

    test('parse: raqamlar, bo\'sh joy/vergul tashlanadi, 0 va noto\'g\'ri null',
        () {
      expect(ZeroPriceRules.parse('12000'), 12000);
      expect(ZeroPriceRules.parse('12 000'), 12000);
      expect(ZeroPriceRules.parse('12,000'), 12000);
      expect(ZeroPriceRules.parse(''), isNull);
      expect(ZeroPriceRules.parse('0'), isNull);
      expect(ZeroPriceRules.parse('000'), isNull);
      expect(ZeroPriceRules.parse('12.5'), isNull);
      expect(ZeroPriceRules.parse('-5'), isNull);
      expect(ZeroPriceRules.parse('abc'), isNull);
      expect(ZeroPriceRules.parse('1' * 12), 111111111111);
      expect(ZeroPriceRules.parse('1' * 13), isNull);
    });

    test('existingManualUnitPrice: qo\'lda narxli aktiv qator', () {
      final dona = makeSoldItem(productId: kZeroId, price: 5000)
        ..isPriceOnlyChanged = true;
      expect(ZeroPriceRules.existingManualUnitPrice([dona], kZeroId), 5000);
      expect(ZeroPriceRules.existingManualUnitPrice([dona], 'boshqa'), isNull);
      expect(ZeroPriceRules.existingManualUnitPrice([dona], null), isNull);

      final notManual = makeSoldItem(productId: kZeroId, price: 5000);
      expect(
          ZeroPriceRules.existingManualUnitPrice([notManual], kZeroId), isNull);

      final deleted = makeSoldItem(productId: kZeroId, price: 5000)
        ..isPriceOnlyChanged = true
        ..isDeleted = true;
      expect(ZeroPriceRules.existingManualUnitPrice([deleted], kZeroId), isNull);

      final gift = makeSoldItem(
          productId: kZeroId, price: 5000, isFreeGift: true)
        ..isPriceOnlyChanged = true;
      expect(ZeroPriceRules.existingManualUnitPrice([gift], kZeroId), isNull);

      final box = makeSoldItem(
          productId: kZeroId, price: 60000, saleType: 2, boxValue: 12)
        ..isPriceOnlyChanged = true;
      expect(ZeroPriceRules.existingManualUnitPrice([box], kZeroId), 5000,
          reason: 'blok narxi / boxValue = dona narx');
    });

    test('applyManualPrice: dona qatori — OPD asl narx tahriri kabi', () {
      final row = makeSoldItem(productId: kZeroId, price: 0)
        ..singleDiscount = 100
        ..discountPercent = 5;
      ZeroPriceRules.applyManualPrice(row, 11200);
      expect(row.price, 11200);
      expect(row.onlyPrice, 11200);
      expect(row.realPrice, 11200);
      expect(row.singleDiscount, 0);
      expect(row.discountPercent, 0);
      expect(row.isPriceOnlyChanged, isTrue);
      expect(row.isPriceChanged, isTrue);
      expect(row.vat, closeTo(11200 * 12 / 112, 0.0001));
    });

    test('applyManualPrice: blok qatori — dona narx × boxValue', () {
      final row = makeSoldItem(
          productId: kZeroId, price: 0, saleType: 2, boxValue: 12);
      ZeroPriceRules.applyManualPrice(row, 5000);
      expect(row.price, 60000);
      expect(row.onlyPrice, 60000);
      expect(row.realPrice, 60000);
      expect(row.isPriceOnlyChanged, isTrue);
    });
  });

  group('Kassirda editPrice bor', () {
    setUp(() => setEmployees(cashierCanEdit: true));

    testWidgets(
        'oyna "narxi belgilanmagan" xabari bilan chiqadi, narx yoziladi, '
        'PIN so\'ralmaydi, qator qo\'lda narx bilan qo\'shiladi', (t) async {
      final h = await host(t);
      await h.add(product());

      expect(h.priceDialog, findsOneWidget);
      expect(find.text(AppLocalizations.of(h.ctx)!.narh_qoyilmagan),
          findsOneWidget);
      expect(find.text('Non (narxsiz)'), findsOneWidget);
      expect(h.rows, isEmpty, reason: 'narx yozilmaguncha savatga tushmaydi');

      await h.typeOnPad('12000');
      expect(h.fieldText, '12000');
      expect(find.text("12 000 so'm"), findsOneWidget);
      await h.confirm();

      expect(h.pinDialog, findsNothing);
      expect(h.priceDialog, findsNothing);
      final row = h.rows.single;
      expect(row.productId, kZeroId);
      expect(row.value, 1);
      expect(row.price, 12000);
      expect(row.onlyPrice, 12000);
      expect(row.realPrice, 12000);
      expect(row.isPriceOnlyChanged, isTrue);
      expect(row.isPriceChanged, isTrue);
      expect(ItemsSingleton.getTotalPrice(h.rows), 12000);
    });

    testWidgets('klaviaturada yozib Enter — ham qo\'shiladi', (t) async {
      final h = await host(t);
      await h.add(product());

      await t.enterText(find.byKey(const Key('zero_price_input')), '7500');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await h.settle();

      expect(h.priceDialog, findsNothing);
      expect(h.rows.single.price, 7500);
    });

    testWidgets('bo\'sh yoki 0 — Qo\'shish o\'chiq, boshidagi 0 yozilmaydi',
        (t) async {
      final h = await host(t);
      await h.add(product());

      expect(h.confirmEnabled, isFalse);
      await h.typeOnPad('0');
      await h.typeOnPad('00');
      expect(h.fieldText, '', reason: 'boshidagi nollar yozilmaydi');
      expect(h.confirmEnabled, isFalse);

      await h.typeOnPad('5');
      expect(h.confirmEnabled, isTrue);
      await h.backspaceOnPad();
      expect(h.fieldText, '');
      expect(h.confirmEnabled, isFalse);

      // O'chiq tugmani bosish hech narsa qilmaydi.
      await h.confirm();
      expect(h.priceDialog, findsOneWidget);
      expect(h.rows, isEmpty);
      await h.cancel();
    });

    testWidgets('Bekor qilish — savatga hech narsa qo\'shilmaydi', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('9000');
      await h.cancel();

      expect(h.priceDialog, findsNothing);
      expect(h.pinDialog, findsNothing);
      expect(h.rows, isEmpty);
    });

    testWidgets(
        'ikkinchi skan — oyna qayta chiqmaydi, qty 2, narx o\'sha',
        (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();

      await h.add(product());
      expect(h.priceDialog, findsNothing);
      final row = h.rows.single;
      expect(row.value, 2);
      expect(row.price, 12000);
      expect(ItemsSingleton.getTotalPrice(h.rows), 24000);
    });

    testWidgets('narxi bor mahsulot — oyna chiqmaydi (o\'zgarishsiz)',
        (t) async {
      final h = await host(t);
      await h.add(ItemsSingleton.getProductById(kPricedId)!);

      expect(h.priceDialog, findsNothing);
      final row = h.rows.single;
      expect(row.price, 9000);
      expect(row.isPriceOnlyChanged, isFalse);
    });

    testWidgets('skaner orqali (findZeroPriceProduct yo\'li)', (t) async {
      final h = await host(t);
      await h.scan(kZeroBarcode);

      expect(h.priceDialog, findsOneWidget);
      await h.typeOnPad('3300');
      await h.confirm();

      expect(h.rows.single.price, 3300);
      expect(h.rows.single.productId, kZeroId);
    });

    testWidgets(
        'oyna ochiqligida asosiy sahifa skaner tutqichi o\'chiq, keyin qaytadi',
        (t) async {
      final h = await host(t);
      h.bl.add(BlStatusChangedEvent(status: BLStatus.home, where: 'test'));
      await h.settle();

      await h.add(product());
      expect(h.bl.status, BLStatus.other,
          reason: 'Backspace asosiy sahifada butun savatni tozalaydi');

      await h.typeOnPad('1000');
      await h.confirm();
      expect(h.bl.status, BLStatus.home);
    });

    testWidgets('kg mahsulot: "1 kg narxi", keyin og\'irlik oynasi ochiladi',
        (t) async {
      useCatalog([product(kg: true)]);
      final h = await host(t);
      await h.add(product(kg: true));

      expect(find.text('1 kg narxini kiriting'), findsOneWidget);
      await h.typeOnPad('45000');
      await h.confirm();

      expect(find.byType(OperationOnProductDialog), findsOneWidget,
          reason: 'kg mahsulot qo\'shilgach og\'irlik oynasi (oldingidek)');
      final row = h.rows.single;
      expect(row.price, 45000);
      expect(row.isKg, isTrue);
      expect(row.isPriceOnlyChanged, isTrue);
    });
  });

  group('Kassirda editPrice yo\'q — PIN', () {
    testWidgets('PIN so\'raladi, rahbar PIN i bilan qo\'shiladi', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();

      expect(h.pinDialog, findsOneWidget);
      expect(h.rows, isEmpty, reason: 'PIN siz qo\'shilmaydi');

      await h.enterPin(kManagerPin);

      expect(h.pinDialog, findsNothing);
      expect(h.priceDialog, findsNothing);
      final row = h.rows.single;
      expect(row.price, 12000);
      expect(row.isPriceOnlyChanged, isTrue);
    });

    testWidgets('ruxsatsiz xodim PIN i — o\'tmaydi, savat bo\'sh', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();

      await h.enterPin(kNoRightsPin);
      expect(h.pinDialog, findsOneWidget, reason: 'PIN oynasi yopilmaydi');
      expect(h.rows, isEmpty);
    });

    testWidgets('faqat o\'chirish (deletePrice) ruxsati — yetmaydi', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();

      await h.enterPin(kDeleteOnlyPin);
      expect(h.pinDialog, findsOneWidget);
      expect(h.rows, isEmpty);
    });

    testWidgets(
        'PIN rad etilsa narx oynasiga qaytadi, narx saqlanadi; '
        'keyin rahbar PIN i bilan qo\'shiladi', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();
      await h.refusePin();

      expect(h.pinDialog, findsNothing);
      expect(h.priceDialog, findsOneWidget);
      expect(h.fieldText, '12000');
      expect(h.rows, isEmpty);

      await h.confirm();
      await h.enterPin(kManagerPin);
      expect(h.rows.single.price, 12000);
    });

    testWidgets('PIN rad etilib Bekor qilinsa — hech narsa qo\'shilmaydi',
        (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();
      await h.refusePin();
      await h.cancel();

      expect(h.priceDialog, findsNothing);
      expect(h.rows, isEmpty);
    });

    testWidgets(
        'ikkinchi skan — narx ham, PIN ham qayta so\'ralmaydi (bir mahsulot = '
        'bir narx)', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();
      await h.enterPin(kManagerPin);

      await h.add(product());
      expect(h.priceDialog, findsNothing);
      expect(h.pinDialog, findsNothing);
      expect(h.rows.single.value, 2);
    });

    testWidgets('savatni tozalagach yangi sotuvda yana so\'raladi', (t) async {
      final h = await host(t);
      await h.add(product());
      await h.typeOnPad('12000');
      await h.confirm();
      await h.enterPin(kManagerPin);

      h.p.getCurrentClient.orderedProducts.clear();
      await h.add(product());
      expect(h.priceDialog, findsOneWidget);
      await h.cancel();
      expect(h.rows, isEmpty);
    });
  });

  group('Markirovkali mahsulot (OFD yoqiq)', () {
    setUp(() async {
      await Pref.setBool(PrefKeys.markCheckWithOfd, true);
      useCatalog([markedZero()]);
      await setEmployees(cashierCanEdit: true);
    });

    testWidgets(
        'avval narx, keyin KM oynasi (narx ko\'rinadi), KM dan keyin qator '
        'qo\'lda narx bilan', (t) async {
      final h = await host(t);
      final item = ItemsSingleton.getProductById(kZeroId)!;
      await h.add(item);

      expect(h.priceDialog, findsOneWidget);
      expect(find.byType(MarkingDialog), findsNothing);
      await h.typeOnPad('15000');
      await h.confirm();

      final dialog = find.byType(MarkingDialog);
      expect(dialog, findsOneWidget);
      expect(t.widget<MarkingDialog>(dialog).price, '15000.0');
      expect(h.rows, isEmpty, reason: 'KM berilmaguncha qator yo\'q');

      t.widget<MarkingDialog>(dialog).onSubmitted(kKm1);
      await h.settle();

      final row = h.rows.single;
      expect(row.mark, kKm1Clean);
      expect(row.marking, isTrue);
      expect(row.price, 15000);
      expect(row.isPriceOnlyChanged, isTrue);
    });

    testWidgets('narx oynasi bekor qilinsa KM oynasi ochilmaydi', (t) async {
      final h = await host(t);
      await h.add(ItemsSingleton.getProductById(kZeroId)!);
      await h.cancel();

      expect(find.byType(MarkingDialog), findsNothing);
      expect(h.rows, isEmpty);
    });

    testWidgets(
        'KM to\'g\'ridan qo\'shilsa (addSeperatedProduct) narx shu yerda '
        'so\'raladi; ikkinchi KM — so\'ralmaydi', (t) async {
      final h = await host(t);
      final item = ItemsSingleton.getProductById(kZeroId)!;

      h.p.addSeperatedProduct(item..mark = kKm1Clean);
      await h.settle();
      expect(h.priceDialog, findsOneWidget);
      await h.typeOnPad('15000');
      await h.confirm();

      h.p.addSeperatedProduct(item..mark = kKm2Clean);
      await h.settle();
      expect(h.priceDialog, findsNothing);

      expect(h.rows, hasLength(2));
      expect(h.rows.map((e) => e.mark).toSet(), {kKm1Clean, kKm2Clean});
      expect(h.rows.every((e) => e.price == 15000), isTrue);
      expect(h.rows.every((e) => e.isPriceOnlyChanged), isTrue);
    });

    testWidgets('KM to\'g\'ridan, narx bekor qilinsa — qator yo\'q', (t) async {
      final h = await host(t);
      final item = ItemsSingleton.getProductById(kZeroId)!;

      h.p.addSeperatedProduct(item..mark = kKm1Clean);
      await h.settle();
      await h.cancel();

      expect(h.rows, isEmpty);
    });

    testWidgets('editPrice yo\'q kassir: KM yo\'lida ham PIN', (t) async {
      await t.runAsync(() => setEmployees());
      final h = await host(t);
      final item = ItemsSingleton.getProductById(kZeroId)!;

      h.p.addSeperatedProduct(item..mark = kKm1Clean);
      await h.settle();
      await h.typeOnPad('15000');
      await h.confirm();
      expect(h.pinDialog, findsOneWidget);
      await h.enterPin(kManagerPin);

      expect(h.rows.single.price, 15000);
      expect(h.rows.single.mark, kKm1Clean);
    });
  });


  group('Chekka holatlar (kassirda editPrice bor)', () {
    setUp(() async {
      await setEmployees(cashierCanEdit: true);
      await Pref.setString(PrefKeys.mxikCode, kMxik);
      useCatalog([
        product(mxik: kMxik),
        product(id: kPricedId, name: 'Pepsi', barcodes: ['4780000000024'], price: 9000),
      ]);
    });

    Future<Host> addedAt(WidgetTester t, String price, {double value = 1}) async {
      final h = await host(t);
      await h.add(product(mxik: kMxik), value: value);
      await h.typeOnPad(price);
      await h.confirm();
      return h;
    }

    testWidgets(
        'serverga JSON: price = yozilgan narx, chegirma 0; fiskal: Price/VAT '
        'yozilgan narxdan, Discount 0', (t) async {
      final h = await addedAt(t, '12000');
      await h.add(product(mxik: kMxik)); // qty 2
      final row = h.rows.single;

      final json = row.toJson();
      expect(json['price'], 12000);
      expect(json['single_item_discount'], 0);
      expect(json['discounts'], isEmpty);
      expect(json['value'], 2);

      final receipt = receiptOf(h.rows);
      expect(receipt.totalPrice, 24000);
      final items = fiscalItems(fiscalWireOf(receipt));
      expect(items, hasLength(1));
      expect(items.single['Price'], 2400000, reason: 'tiyinda, 2 × 12 000');
      expect(items.single['Discount'], 0);
      expect(items.single['VAT'], closeTo(2400000 * 12 / 112, 1));
      expect(ReceiptVat.total(receipt), closeTo(24000 * 12 / 112, 1));
    });

    testWidgets(
        'blok shtrix-kodi (value 12): qator 12 dona × yozilgan narx', (t) async {
      final h = await addedAt(t, '5000', value: 12);
      final row = h.rows.single;
      expect(row.value, 12);
      expect(row.price, 5000);
      expect(ItemsSingleton.getTotalPrice(h.rows), 60000);
    });

    testWidgets('value 0 — narx so\'ralmaydi, eski "0 kg" xabari', (t) async {
      final h = await host(t);
      await h.add(product(mxik: kMxik), value: 0);
      expect(h.priceDialog, findsNothing);
      expect(find.textContaining('0 kg mahsulotni sotish mumkin emas'),
          findsOneWidget);
      expect(h.rows, isEmpty);
    });

    testWidgets(
        'oyna ochiqligida yana skan — ikkinchi oyna ochilmaydi, faqat 1 dona',
        (t) async {
      final h = await host(t);
      h.p.addProduct(
          value: 1, product: product(mxik: kMxik), where: 'test', context: h.ctx);
      h.p.addProduct(
          value: 1, product: product(mxik: kMxik), where: 'test', context: h.ctx);
      await h.settle();
      expect(h.priceDialog, findsOneWidget);

      await h.typeOnPad('12000');
      await h.confirm();
      expect(h.priceDialog, findsNothing);
      expect(h.rows.single.value, 1);
    });

    testWidgets('qator o\'chirilgach qayta qo\'shilsa narx yana so\'raladi',
        (t) async {
      final h = await addedAt(t, '12000');
      h.p.removeLastAdded();
      await h.settle();
      expect(h.rows, isEmpty);

      await h.add(product(mxik: kMxik));
      expect(h.priceDialog, findsOneWidget);
      await h.typeOnPad('13000');
      await h.confirm();
      expect(h.rows.single.price, 13000);
    });

    testWidgets('12 raqamdan ortig\'i yozilmaydi', (t) async {
      final h = await host(t);
      await h.add(product(mxik: kMxik));
      await h.typeOnPad('1234567890123');
      expect(h.fieldText, '123456789012');
      await h.cancel();
    });

    testWidgets('OPD\'da sonni oshirish: narx o\'zgarmaydi (tier 0 ga qaytmaydi)',
        (t) async {
      final h = await addedAt(t, '12000');
      h.p.tapIndexToEdit(0);
      OperationOnProduct.operationOnProductDialog(
        context: h.ctx,
        item: h.p.getCurrentClient.orderedProducts.first,
        isClientMinimumPrice: false,
      );
      await h.settle();
      expect(find.byType(OperationOnProductDialog), findsOneWidget);

      await t.tap(find.byWidgetPredicate(
          (w) => w is LockNumberButton && w.number == '3'));
      // OPD qty taymeri (400 ms) oyna ochiqligida ishlab bo'lsin: +130 da
      // "tez Saqlash" taymeri yopilgan oynaga tegadi (21-task, u yerda
      // tuzatilgan) — bu test faqat narx saqlanishini tekshiradi.
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.widgetWithText(
          MaterialButton, AppLocalizations.of(h.ctx)!.saqlash));
      await h.settle();
      await t.pump(const Duration(seconds: 2));

      final row = h.rows.single;
      expect(row.value, 3);
      expect(row.price, 12000);
      expect(ItemsSingleton.getTotalPrice(h.rows), 36000);
    });

    testWidgets(
        'boshqa mijoz (multi-klient): yangi savatda yana so\'raladi, birinchi '
        'savat o\'zgarmaydi', (t) async {
      final h = await addedAt(t, '12000');
      final first = h.p.getCurrentClient;
      h.p.addClient();
      await h.settle();
      expect(identical(h.p.getCurrentClient, first), isFalse);

      await h.add(product(mxik: kMxik));
      expect(h.priceDialog, findsOneWidget);
      await h.typeOnPad('15000');
      await h.confirm();

      expect(h.rows.single.price, 15000);
      expect(first.orderedProducts.single.price, 12000);
    });
  });

  group('Avto-diskont bor', () {
    setUp(() async {
      await setEmployees(cashierCanEdit: true);
      await HiveBoxes.getDiscounts().clear();
      await HiveBoxes.getDiscounts().add(allProducts10());
      DiscountSingleton.resetAll();
    });

    testWidgets(
        'narxi bor mahsulotga 10% tushadi, qo\'lda narxli qatorga yo\'q '
        '(OPD qo\'lda narx bilan izchil)', (t) async {
      final h = await host(t);
      await h.add(ItemsSingleton.getProductById(kPricedId)!);
      expect(h.rows.single.price, 8100, reason: 'diskont ishlayotgani: 9000 − 10%');

      await h.add(product());
      await h.typeOnPad('10000');
      await h.confirm();
      final zero = h.rows.firstWhere((e) => e.productId == kZeroId);
      expect(zero.price, 10000);
      expect(zero.singleDiscount, 0);
      expect(zero.productDiscount, isEmpty);
    });
  });

  group('Tarozi va rus tili', () {
    setUp(() => setEmployees(cashierCanEdit: true));

    testWidgets('tarozi yorlig\'i (0.35 kg): og\'irlik oynasi ochilmaydi',
        (t) async {
      useCatalog([product(kg: true)]);
      final h = await host(t);
      h.p.addProduct(
          value: 0.35,
          product: product(kg: true),
          where: 'test',
          context: h.ctx,
          isTarozi: true);
      await h.settle();

      expect(find.text('1 kg narxini kiriting'), findsOneWidget);
      await h.typeOnPad('40000');
      await h.confirm();

      expect(find.byType(OperationOnProductDialog), findsNothing);
      final row = h.rows.single;
      expect(row.value, 0.35);
      expect(row.price, 40000);
      expect(ItemsSingleton.getTotalPrice(h.rows), closeTo(14000, 0.01));
    });

    testWidgets('rus tilida matnlar', (t) async {
      final h = Host(t, freshProvider());
      h.locale = const Locale('ru');
      await h.pump();
      await h.add(product());

      expect(find.text('Цена выбранного товара еще не определена!!!'),
          findsOneWidget);
      expect(find.text('Введите цену продажи'), findsOneWidget);
      await h.typeOnPad('2500');
      expect(find.text('2 500 сум'), findsOneWidget);
      await h.cancel();
    });
  });
}
