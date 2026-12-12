// Obrazets (namuna) chek — 31-task testlari.
//
// Talab: savatdagi mahsulotlardan tugma bosilganda SOTUVSIZ chek chiqsin,
// sotuv chekidan aniq ajralib tursin (tepada qora "OBRAZETS"), Soliq QR yo'q.
// Savol: chek raqami — obrazets E24 ni "yeb" qo'ysa adminkada bo'shliq
// bo'ladimi? Qaror: obrazets raqam OLMAYDI (PrefKeys.checkNo o'zgarmaydi).
//
// Qamrov:
//   * SampleReceiptBuilder — raqam/ObjectBox/server yo'q, savat qatorlari
//     o'zgarmaydi, o'chirilganlar chiqmaydi, mijoz/supplier nomi, xizmat
//     vaqti va "tepa" chegirma holatiga tegmaydi, sotuv cheki bilan paritet;
//   * SampleReceiptAction — printed / noPrinter / failed / busy / emptyCart;
//   * PDF komponentlari — OBRAZETS yozuvi, raqam yo'q, STIR/to'lov/QR yo'q;
//     57 va 80 mm PDF to'liq yig'iladi (70+ qatorli bo'laklar ham);
//   * printCheck(isSample) — kompaniya nusxalari prefiga tegmaydi;
//   * tugma — bo'sh savatda o'chiq, bosilganda chek chiqadi, savat qoladi.
//
// 32-task (2026-12-12): tugma tepadagi panelga ko'chdi, sozlamadan yoqiladi
// (standart o'chiq); ruxsat — mahsulot o'chirish (`deletePrice`). Ruxsatsiz
// kassirdan ruxsati bor xodimning paroli so'raladi, chekda "Sotuvchi" — parol
// kiritgan xodim.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:invan2/app_navigation.dart';
import 'package:invan2/changes/domain/receipt/receipt_builder.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_access.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_builder.dart';
import 'package:invan2/changes/models/client_model.dart';
import 'package:invan2/changes/models/discount_model.dart';
import 'package:invan2/changes/models/six_client_model.dart';
import 'package:invan2/changes/models/supplier_model.dart';
import 'package:invan2/changes/providers/ordering/sample_receipt_action.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/changes/providers/settings_provider.dart';
import 'package:invan2/changes/services/cashier_service_time/cashier_service_time_service.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/singleton/receipt_singleton_4.dart';
import 'package:invan2/features/home/bloc/barcode_listener_bloc/bl_bloc.dart';
import 'package:invan2/features/home/features/home_orders/calculation_part/total_price_dialog/bloc/tp_bloc.dart';
import 'package:invan2/features/home/features/home_orders/calculation_part/total_price_dialog/discount_type_status.dart';
import 'package:invan2/features/home/features/home_orders/order_buttons/sample_receipt_button.dart';
import 'package:invan2/features/home/features/operation_on_product/delete_item/input_alert_dialog.dart';
import 'package:invan2/features/printing/api/components/sold_api_components.dart';
import 'package:invan2/features/printing/api/print_sold_api.dart';
import 'package:invan2/features/printing/methods/printing_methods.dart';
import 'package:invan2/features/printing/model/printer_model.dart';
import 'package:invan2/utils/utils.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'support/provider_harness.dart';

SixClientModel4 slot(List<ReceiptModelSoldItem4> items,
    {ClientModel? client}) {
  final s = SixClientModel4(
    clientNumber: 3,
    lastAddedIndex: -1,
    orderedProducts: items,
    discountAmountFromNewClient: 0,
  );
  s.selectedClient = client;
  return s;
}

SupplierModel supplier() => SupplierModel(
      id: 'sup-31',
      supplierCompanyName: 'Olma cherry',
      agreementNumber: const [],
      name: 'Ayyubhon',
      phoneNumber: const [],
      externalId: '',
      status: '',
      contact: '',
      inn: '508580803',
      email: '',
    );

DiscountModel disc(double total, {String name = 'Aksiya'}) => DiscountModel(
    idd: 'd-$name', name: name, total: total, type: 'percent', value: 10);

/// Qatorning taqqoslash uchun "suratini" oladi (o'zgarmaganini tekshirish).
Map<String, Object?> snap(ReceiptModelSoldItem4 r) => {
      'value': r.value,
      'price': r.price,
      'onlyPrice': r.onlyPrice,
      'realPrice': r.realPrice,
      'singleDiscount': r.singleDiscount,
      'mark': r.mark,
      'boxMark': r.boxMark,
      'name': r.productName,
      'saleType': r.saleType,
      'boxValue': r.boxValue,
      'boxQuantity': r.boxQuantity,
      'discounts': r.discount.length,
    };

/// pdf widget daraxtidagi barcha matnlar (Builder ichidagilardan tashqari).
List<String> pdfTexts(pw.Widget root) {
  final out = <String>[];
  void span(pw.InlineSpan s) {
    if (s is pw.TextSpan) {
      if (s.text != null) out.add(s.text!);
      for (final c in s.children ?? const <pw.InlineSpan>[]) {
        span(c);
      }
    }
  }

  void visit(pw.Widget? w) {
    if (w == null) return;
    if (w is pw.RichText) {
      span(w.text);
    } else if (w is pw.MultiChildWidget) {
      for (final c in w.children) {
        visit(c);
      }
    } else if (w is pw.SingleChildWidget) {
      visit(w.child);
    } else if (w is pw.Container) {
      visit(w.child);
    }
  }

  visit(root);
  return out;
}

const kSale = 'E';

const kManagerId = 'rahbar-1';
const kManagerName = 'Rahbar';
const kManagerPin = '7777';
const kNoRightsPin = '2222';

/// Joriy kassir ([cashierCanDelete] — mahsulot o'chirish ruxsati), ruxsati
/// bor rahbar va ruxsatsiz boshqa kassir.
Future<void> setEmployees({required bool cashierCanDelete}) async {
  final box = HiveBoxes.getEmployees();
  await box.clear();
  await box.add(Employee(
    user:
        EmployeeUser(id: kCashierId, firstName: kCashierName, passCode: '1111'),
    access: EmployeeAccess(deletePrice: cashierCanDelete),
  ));
  await box.add(Employee(
    user: EmployeeUser(
        id: kManagerId, firstName: kManagerName, passCode: kManagerPin),
    access: EmployeeAccess(deletePrice: true),
  ));
  await box.add(Employee(
    user: EmployeeUser(
        id: 'kassir-2', firstName: 'Kassir2', passCode: kNoRightsPin),
    access: EmployeeAccess(deletePrice: false, receiptHistory: true),
  ));
}

Employee manager() => HiveBoxes.getEmployees()
    .values
    .cast<Employee>()
    .firstWhere((e) => e.user?.id == kManagerId);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('sample_receipt_test');
    if (!Hive.isAdapterRegistered(PrinterModelAdapter().typeId)) {
      Hive.registerAdapter(PrinterModelAdapter());
    }
    await Hive.openBox<PrinterModel>(HiveBoxNames.printers);
    await Pref.setString(PrefKeys.posName, 'Kassa-31');
    await Pref.setString(PrefKeys.cashierName, kCashierName);
    await Pref.setString(PrefKeys.checkId, kSale);
  });
  tearDownAll(tearDownPosTestEnv);

  setUp(() async {
    // Oxirgi sotuv E23 bo'lgan holat: keyingi sotuv E24 bo'lishi kerak.
    await Pref.setInt(PrefKeys.checkNo, 24);
    DiscountTypeStatus.disTypeStatus = TpStatus.discount;
  });

  group('SampleReceiptBuilder — sotuvsiz chek modeli', () {
    test('raqam olinmaydi: checkNo 24 qoladi, keyingi sotuv E24', () async {
      final s = slot([makeSoldItem(price: 5000, value: 2)]);
      for (int i = 0; i < 3; i++) {
        SampleReceiptBuilder.build(
            sixClient: s, selectedSupplier: null, isTpEdited: true);
      }
      expect(Pref.getInt(PrefKeys.checkNo, 1), 24);
      expect(await ReceiptSingleton4.getCheckNo(), 'E24');
    });

    test('asosiy maydonlar: raqamsiz, to\'lovsiz, qarzsiz, jami to\'g\'ri', () {
      final s = slot([
        makeSoldItem(productId: 'a', price: 5000, value: 2),
        makeSoldItem(productId: 'b', name: 'Non', price: 3500, value: 1),
      ]);
      final at = DateTime(2026, 12, 12, 10, 30);
      final r = SampleReceiptBuilder.build(
          sixClient: s, selectedSupplier: null, isTpEdited: true, now: at);
      expect(r.externalId, '');
      expect(r.orderId, '');
      expect(r.orderType, 'sample');
      expect(r.isRefund, isFalse);
      expect(r.payment, isEmpty);
      expect(r.hasDept, isFalse);
      expect(r.uploaded, isFalse);
      expect(r.totalPrice, 13500);
      expect(r.date, at.millisecondsSinceEpoch);
      expect(r.posName, 'Kassa-31');
      expect(r.cashierName, kCashierName);
      expect(r.soldItemList.map((e) => e.productId), ['a', 'b']);
    });

    test('savat qatorlari o\'zgarmaydi (chegirma, KM, blok+dona birlashuvi)',
        () {
      final box = makeSoldItem(
          productId: 'cola',
          name: 'Cola //blok',
          price: 60000,
          value: 1,
          saleType: 2,
          boxValue: 12,
          boxQuantity: 1,
          marking: true,
          mark: '0104780000000001215ABC\u001d93XYZ');
      final loose = makeSoldItem(
          productId: 'cola',
          name: 'Cola',
          price: 5000,
          value: 3,
          marking: true,
          mark: '0104780000000001215DEF\u001d93QWE');
      final discounted = makeSoldItem(
          productId: 'choy', name: 'Choy', price: 9000, realPrice: 10000);
      discounted.discount.add(disc(1000));
      final cart = [box, loose, discounted];
      final before = cart.map(snap).toList();

      final r = SampleReceiptBuilder.build(
          sixClient: slot(cart), selectedSupplier: null, isTpEdited: true);

      expect(cart.length, 3, reason: 'savatdagi qatorlar soni o\'zgarmasin');
      expect(cart.map(snap).toList(), before);
      // Chekda esa sotuv chekidagidek birlashgan: 1 blok (12) + 3 dona = 15.
      final cola = r.soldItemList.firstWhere((e) => e.productId == 'cola');
      expect(cola.value, 15);
      expect(cola.boxQuantity, 1);
      expect(cola.productName, 'Cola');
      expect(r.soldItemList.length, 2);
      expect(identical(cola, box), isFalse);
      expect(r.soldItemList.any((e) => identical(e, discounted)), isFalse);
    });

    test('o\'chirilgan (qizil) qatorlar chiqmaydi va jamiga kirmaydi', () {
      final r = SampleReceiptBuilder.build(
        sixClient: slot([
          makeSoldItem(productId: 'a', price: 5000),
          makeSoldItem(productId: 'del', price: 99000, isDeleted: true),
        ]),
        selectedSupplier: null,
        isTpEdited: true,
      );
      expect(r.soldItemList.map((e) => e.productId), ['a']);
      expect(r.totalPrice, 5000);
    });

    test('supplier tanlangan bo\'lsa nomi "Xaridor" o\'rnida, id saqlanadi', () {
      final r = SampleReceiptBuilder.build(
        sixClient: slot([makeSoldItem()]),
        selectedSupplier: supplier(),
        isTpEdited: true,
      );
      expect(r.clientName, 'Olma cherry');
      expect(r.supplierId, 'sup-31');
    });

    test('mijoz tanlangan bo\'lsa mijoz ismi chiqadi', () {
      final r = SampleReceiptBuilder.build(
        sixClient: slot([makeSoldItem()],
            client: ClientModel(
                id: 'c1', phoneNumber: '998900000000', firstName: 'Vali')),
        selectedSupplier: null,
        isTpEdited: true,
      );
      expect(r.clientName, 'Vali');
      expect(r.clientId, 'c1');
    });

    test('kassir xizmat vaqti sarflanmaydi — keyingi sotuvga qoladi', () {
      final s = slot([makeSoldItem()]);
      CashierServiceTimeService.instance.onProductAdded(s.clientNumber);
      SampleReceiptBuilder.build(
          sixClient: s, selectedSupplier: null, isTpEdited: true);
      expect(
          CashierServiceTimeService.instance.takeStartedTime(s.clientNumber),
          isNotNull);
    });

    test('"tepa" chegirma holati (DiscountTypeStatus) o\'zgarmaydi', () {
      DiscountTypeStatus.disTypeStatus = TpStatus.summa;
      SampleReceiptBuilder.build(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true);
      expect(DiscountTypeStatus.disTypeStatus, TpStatus.summa);
    });

    test('canBuild: bo\'sh / hammasi o\'chirilgan / jami 0 — false', () {
      expect(SampleReceiptBuilder.canBuild(slot([])), isFalse);
      expect(
          SampleReceiptBuilder.canBuild(
              slot([makeSoldItem(isDeleted: true)])),
          isFalse);
      expect(
          SampleReceiptBuilder.canBuild(
              slot([makeSoldItem(price: 0, isFreeGift: true)])),
          isFalse);
      expect(SampleReceiptBuilder.canBuild(slot([makeSoldItem()])), isTrue);
    });

    for (final tp in [true, false]) {
      test('paritet: qatorlar sotuv cheki bilan bir xil (isTpEdited=$tp)', () {
        List<ReceiptModelSoldItem4> cart() {
          final d = makeSoldItem(
              productId: 'choy', name: 'Choy', price: 9000, realPrice: 10000);
          d.discount.add(disc(1000, name: 'single'));
          final e = makeSoldItem(
              productId: 'shakar', name: 'Shakar', price: 13500,
              realPrice: 15000, value: 2);
          e.discount.add(disc(1500));
          return [
            d,
            e,
            makeSoldItem(productId: 'non', price: 4000, value: 3),
            makeSoldItem(
                productId: 'kg', name: 'Olma', price: 18000, value: 0.75,
                isKg: true),
          ];
        }

        final sample = SampleReceiptBuilder.build(
            sixClient: slot(cart()), selectedSupplier: null, isTpEdited: tp);
        final saleCart = cart();
        final sale = ReceiptSingleton4.consolidateSoldItems(ReceiptBuilder.build(
          sixClient: slot(saleCart),
          selectedSupplier: null,
          currentClientDiscountPercent: null,
          currentCart: saleCart,
          totalPrice: 0,
          zdachaToCashBack: 0,
          sdacha: 0,
          fromPointBalance: 0,
          comments: '',
          showComments: true,
          payments: const [],
          orphanDeletedItems: const [],
          isTpEdited: tp,
        ));
        expect(sample.soldItemList.map(snap).toList(),
            sale.soldItemList.map(snap).toList());
        expect(sample.totalPrice, 9000 + 27000 + 12000 + 13500);
      });
    }
  });

  group('SampleReceiptAction — chop etish natijalari', () {
    late Future<bool> Function(ReceiptModel4) original;
    setUp(() => original = SampleReceiptAction.printer);
    tearDown(() => SampleReceiptAction.printer = original);

    test('printed: printer bir marta, savat va raqam o\'zgarmaydi', () async {
      final printed = <ReceiptModel4>[];
      SampleReceiptAction.printer = (r) async {
        printed.add(r);
        return true;
      };
      final cart = [makeSoldItem(price: 7000, value: 2)];
      final res = await SampleReceiptAction()
          .run(sixClient: slot(cart), selectedSupplier: null, isTpEdited: true);
      expect(res, SampleReceiptResult.printed);
      expect(printed, hasLength(1));
      expect(printed.single.totalPrice, 14000);
      expect(cart, hasLength(1));
      expect(Pref.getInt(PrefKeys.checkNo, 1), 24);
    });

    test('noPrinter: printer topilmasa', () async {
      SampleReceiptAction.printer = (r) async => false;
      final res = await SampleReceiptAction().run(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true);
      expect(res, SampleReceiptResult.noPrinter);
    });

    test('failed: xato — keyingi bosish yana ishlaydi', () async {
      int calls = 0;
      SampleReceiptAction.printer = (r) async {
        calls++;
        if (calls == 1) throw Exception('printer offline');
        return true;
      };
      final a = SampleReceiptAction();
      final s = slot([makeSoldItem()]);
      expect(
          await a.run(sixClient: s, selectedSupplier: null, isTpEdited: true),
          SampleReceiptResult.failed);
      expect(a.isBusy, isFalse);
      expect(
          await a.run(sixClient: s, selectedSupplier: null, isTpEdited: true),
          SampleReceiptResult.printed);
    });

    test('busy: chop etilayotganda ikkinchi bosish — bitta chek', () async {
      final gate = Completer<bool>();
      int calls = 0;
      SampleReceiptAction.printer = (r) {
        calls++;
        return gate.future;
      };
      final a = SampleReceiptAction();
      final s = slot([makeSoldItem()]);
      final first =
          a.run(sixClient: s, selectedSupplier: null, isTpEdited: true);
      final second =
          await a.run(sixClient: s, selectedSupplier: null, isTpEdited: true);
      expect(second, SampleReceiptResult.busy);
      gate.complete(true);
      expect(await first, SampleReceiptResult.printed);
      expect(calls, 1);
    });

    test('emptyCart: printer chaqirilmaydi', () async {
      int calls = 0;
      SampleReceiptAction.printer = (r) async {
        calls++;
        return true;
      };
      final res = await SampleReceiptAction()
          .run(sixClient: slot([]), selectedSupplier: null, isTpEdited: true);
      expect(res, SampleReceiptResult.emptyCart);
      expect(calls, 0);
    });

    test('approvedBy: chekda sotuvchi — parol kiritgan xodim, kassir emas',
        () async {
      await setEmployees(cashierCanDelete: false);
      final printed = <ReceiptModel4>[];
      SampleReceiptAction.printer = (r) async {
        printed.add(r);
        return true;
      };
      final res = await SampleReceiptAction().run(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true,
          approvedBy: manager());
      expect(res, SampleReceiptResult.printed);
      expect(printed.single.cashierName, kManagerName);
      expect(printed.single.cashierId, kManagerId);
      // Kassir sessiyasi o'zgarmaydi.
      expect(Pref.getString(PrefKeys.cashierName, ''), kCashierName);
      expect(Pref.getString(PrefKeys.cashierId, ''), kCashierId);
    });

    test('approvedBy yo\'q: sotuvchi — joriy kassir', () async {
      final printed = <ReceiptModel4>[];
      SampleReceiptAction.printer = (r) async {
        printed.add(r);
        return true;
      };
      await SampleReceiptAction().run(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true);
      expect(printed.single.cashierName, kCashierName);
      expect(printed.single.cashierId, kCashierId);
    });

    test('provider.printSampleReceipt joriy savatni ishlatadi', () async {
      final printed = <ReceiptModel4>[];
      SampleReceiptAction.printer = (r) async {
        printed.add(r);
        return true;
      };
      final p = freshProvider();
      p.getCurrentClient.orderedProducts
          .add(makeSoldItem(productId: 'x', price: 2500, value: 4));
      expect(await p.printSampleReceipt(), SampleReceiptResult.printed);
      expect(printed.single.soldItemList.single.productId, 'x');
      expect(p.getCurrentClient.orderedProducts, hasLength(1));
    });
  });

  group('Chek ko\'rinishi (PDF komponentlari)', () {
    final style = pw.TextStyle(fontSize: 10);

    ReceiptModel4 sampleReceipt() => SampleReceiptBuilder.build(
        sixClient: slot([makeSoldItem(price: 5000, value: 2)]),
        selectedSupplier: supplier(),
        isTpEdited: true);

    test('tepa: "Chek №: OBRAZETS", sotuv turi obrazets, STIR yo\'q', () async {
      await Pref.setBool(PrefKeys.withOFD, true);
      await Pref.setString(PrefKeys.organizationINN, '123456789');
      final t = pdfTexts(SoldApiComponents.buildSoldCheckTop(
          receipt4: sampleReceipt(),
          method: null,
          myStyle: style,
          client: null,
          info: null,
          isSample: true));
      expect(t, contains('Chek №:  OBRAZETS'));
      expect(t, contains('Sotuv turi:   Obrazets (sotuv emas)'));
      expect(t.any((s) => s.contains('STIR')), isFalse);
      expect(t, contains('Xaridor:   Olma cherry'));
      await Pref.setBool(PrefKeys.withOFD, false);
    });

    test('sotuv cheki tepasi o\'zgarmagan: raqam va "Sotuv"', () {
      final r = sampleReceipt()..externalId = 'E24';
      final t = pdfTexts(SoldApiComponents.buildSoldCheckTop(
          receipt4: r, method: null, myStyle: style, client: null, info: null));
      expect(t, contains('Chek №:  E24'));
      expect(t, contains('Sotuv turi:   Sotuv'));
      expect(t.any((s) => s.contains('OBRAZETS')), isFalse);
    });

    test('obrazets: "Sotuvchi" — chek modelidagi xodim (parol kiritgan)', () {
      final r = SampleReceiptBuilder.build(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true,
          sellerId: kManagerId,
          sellerName: kManagerName);
      final t = pdfTexts(SoldApiComponents.buildSoldCheckTop(
          receipt4: r,
          method: null,
          myStyle: style,
          client: null,
          info: null,
          isSample: true));
      expect(t, contains('Sotuvchi:   $kManagerName'));
      expect(t, isNot(contains('Sotuvchi:   $kCashierName')));
    });

    test('obrazets parolsiz: "Sotuvchi" — joriy kassir', () {
      final t = pdfTexts(SoldApiComponents.buildSoldCheckTop(
          receipt4: sampleReceipt(),
          method: null,
          myStyle: style,
          client: null,
          info: null,
          isSample: true));
      expect(t, contains('Sotuvchi:   $kCashierName'));
    });

    test('sotuv cheki "Sotuvchi" eskicha — prefdagi kassir', () {
      final r = sampleReceipt()
        ..externalId = 'E24'
        ..cashierName = 'Boshqa';
      final t = pdfTexts(SoldApiComponents.buildSoldCheckTop(
          receipt4: r, method: null, myStyle: style, client: null, info: null));
      expect(t, contains('Sotuvchi:   $kCashierName'));
    });

    test('past: jami bor, to\'lov/qaytim qatorlari yo\'q', () {
      final t = pdfTexts(SoldApiComponents.buildBottom(
          sampleReceipt(), style, style, 0, 0,
          isSample: true));
      expect(t, contains('HAMMASI'));
      expect(t.any((s) => s.contains("To'lov")), isFalse);
      expect(t.any((s) => s.contains('Qaytim')), isFalse);
    });

    test('sotuv cheki pasti o\'zgarmagan: to\'lov turi chiqadi', () {
      final r = sampleReceipt();
      r.payment.add(
          ReceiptModelPaymentType4(name: 'cash', payId: 'c', value: 10000));
      final t = pdfTexts(SoldApiComponents.buildBottom(r, style, style, 0, 0));
      expect(t.any((s) => s.startsWith("To'lov turi")), isTrue);
    });

    test('qora blok: OBRAZETS + SOTUV CHEKI EMAS, qora fonda', () {
      final font = pw.Font.helvetica();
      final banner = SoldApiComponents.buildSampleBanner(font, PdfPageFormat.mm)
          as pw.Container;
      expect(banner.decoration?.color, PdfColors.black);
      expect(pdfTexts(banner), ['OBRAZETS', 'SOTUV CHEKI EMAS']);
    });

    for (final paper in [57, 80]) {
      test('$paper mm PDF to\'liq yig\'iladi (obrazets va sotuv)', () async {
        final r = sampleReceipt();
        Future<List<int>> gen(bool sample) => paper == 80
            ? PrintSoldApi.generatePdf80(
                receiptsCreateGroup: r,
                sdacha: 0,
                companyName: '',
                copyNumber: 1,
                isCut: true,
                isSample: sample)
            : PrintSoldApi.generatePdf57(
                receiptsCreateGroup: r,
                sdacha: 0,
                companyName: '',
                isSample: sample);
        final sample = await gen(true);
        final sale = await gen(false);
        expect(sample.length, greaterThan(1000));
        expect(sale.length, greaterThan(1000));
      });
    }

    test('80 mm: 70+ qatorli obrazets bo\'laklari yig\'iladi', () async {
      final items = List.generate(
          75, (i) => makeSoldItem(productId: 'p$i', name: 'Mahsulot $i'));
      final r = SampleReceiptBuilder.build(
          sixClient: slot(items), selectedSupplier: null, isTpEdited: true);
      final first = await PrintSoldApi.generatePdf80(
          receiptsCreateGroup: r, sdacha: 0, companyName: '', isSample: true);
      final last = await PrintSoldApi.generatePdf80(
          receiptsCreateGroup: r,
          sdacha: 0,
          companyName: '',
          isTop: false,
          isCut: true,
          list: List.of(r.soldItemList),
          isSample: true);
      expect(first.length, greaterThan(1000));
      expect(last.length, greaterThan(1000));
    });
  });

  group('printCheck(isSample) — haqiqiy chop etish yo\'li', () {
    const channel = MethodChannel('net.nfet.printing');

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'listPrinters') return <dynamic>[];
        return null;
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('printer yo\'q — false; kompaniya nusxalari prefiga tegilmaydi',
        () async {
      await HiveBoxes.getPrinters().clear();
      await Pref.setInt(PrefKeys.companyResipt, 3);
      await Pref.setString(PrefKeys.companyNameDialog, 'Filial-2');
      final r = SampleReceiptBuilder.build(
          sixClient: slot([makeSoldItem()]),
          selectedSupplier: null,
          isTpEdited: true);
      final ok = await PrintingMethods.printCheck(r, 0, isSample: true);
      expect(ok, isFalse);
      expect(Pref.getInt(PrefKeys.companyResipt, 1), 3);
      expect(Pref.getString(PrefKeys.companyNameDialog, ''), 'Filial-2');
      await Pref.removeWithKey(PrefKeys.companyResipt);
      await Pref.removeWithKey(PrefKeys.companyNameDialog);
    });
  });

  group('Ruxsat va sozlama', () {
    test('canPrint: faqat mahsulot o\'chirish (deletePrice) ruxsati', () {
      Employee e(EmployeeAccess? a) =>
          Employee(user: EmployeeUser(id: 'x', firstName: 'X'), access: a);
      expect(SampleReceiptAccess.canPrint(e(EmployeeAccess(deletePrice: true))),
          isTrue);
      expect(
          SampleReceiptAccess.canPrint(e(EmployeeAccess(deletePrice: false))),
          isFalse);
      // Boshqa ruxsatlar (chek tarixi, savatni bekor qilish, narx) yetmaydi.
      expect(
          SampleReceiptAccess.canPrint(e(EmployeeAccess(
              receiptHistory: true, deleteS: true, editPrice: true))),
          isFalse);
      expect(SampleReceiptAccess.canPrint(e(null)), isFalse);
      expect(SampleReceiptAccess.canPrint(null), isFalse);
    });

    test('sotuvchi ismi — PIN bilan kirishdagi kabi firstName', () {
      final e = Employee(
          user: EmployeeUser(id: 'r-9', firstName: 'Dilshod', lastName: 'A'));
      expect(SampleReceiptAccess.sellerName(e), 'Dilshod');
      expect(SampleReceiptAccess.sellerId(e), 'r-9');
    });

    test('sozlama: standart o\'chiq, yoqilsa saqlanadi', () async {
      await Pref.removeWithKey(SettingsProvider.showSampleReceiptButtonKey);
      expect(SettingsProvider().showSampleReceiptButton, isFalse);
      final sp = SettingsProvider();
      int notified = 0;
      sp.addListener(() => notified++);
      sp.setShowSampleReceiptButton(true);
      expect(sp.showSampleReceiptButton, isTrue);
      expect(notified, 1);
      expect(SettingsProvider().showSampleReceiptButton, isTrue);
      sp.setShowSampleReceiptButton(false);
      expect(SettingsProvider().showSampleReceiptButton, isFalse);
    });
  });

  group('Obrazets tugmasi (tepadagi panel)', () {
    late Future<bool> Function(ReceiptModel4) original;
    setUp(() {
      original = SampleReceiptAction.printer;
      // Parol oynasidagi VisibilityDetector yopilganda 500 ms taymer qoldiradi.
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
    });
    tearDown(() async {
      SampleReceiptAction.printer = original;
      await setEmployees(cashierCanDelete: true);
    });

    Future<OrderingProvider4> pump(WidgetTester tester,
        {String locale = 'uz',
        bool cashierCanDelete = true,
        Size screen = const Size(1920, 1080)}) async {
      await tester.runAsync(
          () => setEmployees(cashierCanDelete: cashierCanDelete));
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final p = freshProvider();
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
            locale: Locale(locale),
            home: Builder(builder: (c) {
              SizeConfig().init(c);
              return Scaffold(
                appBar: AppBar(
                  toolbarHeight: SizeConfig.v * 9.2,
                  actions: const [SampleReceiptButton()],
                ),
                body: const SizedBox(),
              );
            }),
          ),
        ),
      );
      await tester.pump();
      return p;
    }

    ButtonStyleButton button(WidgetTester t) => t.widget<ButtonStyleButton>(
        find.byKey(const Key('sample_receipt_button')));

    Future<void> addToCart(WidgetTester t, OrderingProvider4 p,
        {double price = 5000, double value = 1}) async {
      p.getCurrentClient.orderedProducts
          .add(makeSoldItem(price: price, value: value));
      p.notifyListeners();
      await t.pump();
    }

    Future<void> tapButton(WidgetTester t) async {
      await t.tap(find.byKey(const Key('sample_receipt_button')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> enterPin(WidgetTester t, String pin) async {
      await t.enterText(
          find.descendant(
              of: find.byType(InputAlertDialog),
              matching: find.byType(TextField)),
          pin);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    List<ReceiptModel4> capture() {
      final printed = <ReceiptModel4>[];
      SampleReceiptAction.printer = (r) async {
        printed.add(r);
        return true;
      };
      return printed;
    }

    testWidgets('bo\'sh savatda o\'chiq, mahsulot qo\'shilsa yonadi',
        (tester) async {
      final p = await pump(tester);
      expect(find.text('Obrazets chek'), findsOneWidget);
      expect(button(tester).onPressed, isNull);
      await addToCart(tester, p);
      expect(button(tester).onPressed, isNotNull);
    });

    testWidgets(
        'ruxsati bor kassir: parol so\'ralmaydi, chek chiqadi, sotuvchi — kassir',
        (tester) async {
      final printed = capture();
      final p = await pump(tester);
      await addToCart(tester, p, price: 5000, value: 3);
      await tapButton(tester);
      expect(find.byType(InputAlertDialog), findsNothing);
      expect(printed, hasLength(1));
      expect(printed.single.totalPrice, 15000);
      expect(printed.single.cashierName, kCashierName);
      expect(p.getCurrentClient.orderedProducts, hasLength(1));
      expect(Pref.getInt(PrefKeys.checkNo, 1), 24);
      expect(find.text('Obrazets chek chiqarildi (sotuv qilinmadi)'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'ruxsatsiz kassir: parol so\'raladi; rahbar paroli — chek, sotuvchi rahbar',
        (tester) async {
      final printed = capture();
      final p = await pump(tester, cashierCanDelete: false);
      await addToCart(tester, p);
      await tapButton(tester);
      expect(find.byType(InputAlertDialog), findsOneWidget);
      expect(printed, isEmpty);

      await enterPin(tester, kManagerPin);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(InputAlertDialog), findsNothing);
      expect(printed, hasLength(1));
      expect(printed.single.cashierName, kManagerName);
      expect(printed.single.cashierId, kManagerId);
      // Kassir sessiyasi o'zgarmaydi — keyingi sotuv yana kassir nomidan.
      expect(Pref.getString(PrefKeys.cashierId, ''), kCashierId);
      expect(Pref.getString(PrefKeys.cashierName, ''), kCashierName);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('ruxsatsiz xodim paroli — chek chiqmaydi, oyna qoladi',
        (tester) async {
      final printed = capture();
      final p = await pump(tester, cashierCanDelete: false);
      await addToCart(tester, p);
      await tapButton(tester);
      await enterPin(tester, kNoRightsPin);
      expect(find.byType(InputAlertDialog), findsOneWidget);
      // O'z paroli (kassirda ruxsat yo'q) ham o'tmaydi.
      await enterPin(tester, '1111');
      expect(find.byType(InputAlertDialog), findsOneWidget);
      // Noto'g'ri parol.
      await enterPin(tester, '0000');
      expect(find.byType(InputAlertDialog), findsOneWidget);
      expect(printed, isEmpty);
      // Oynani yopib, skaner taymerlari tugasin.
      await tester.tapAt(const Offset(5, 1000));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(InputAlertDialog), findsNothing);
    });

    testWidgets('parol oynasi yopilsa (bekor) — chek chiqmaydi',
        (tester) async {
      final printed = capture();
      final p = await pump(tester, cashierCanDelete: false);
      await addToCart(tester, p);
      await tapButton(tester);
      expect(find.byType(InputAlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 1000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(InputAlertDialog), findsNothing);
      expect(printed, isEmpty);
      // Keyingi bosishda yana so'raladi.
      await tapButton(tester);
      expect(find.byType(InputAlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 1000));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('tor ekran (1024×768): faqat ikonka, yozuv tooltip\'da, ishlaydi',
        (tester) async {
      final printed = capture();
      final p =
          await pump(tester, screen: const Size(1024, 768));
      expect(find.text('Obrazets chek'), findsNothing);
      expect(find.byTooltip('Obrazets chek'), findsOneWidget);
      await addToCart(tester, p);
      await tapButton(tester);
      expect(printed, hasLength(1));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('printer yo\'q — ogohlantirish (rus tilida)', (tester) async {
      SampleReceiptAction.printer = (r) async => false;
      final p = await pump(tester, locale: 'ru');
      expect(find.text('Образец чека'), findsOneWidget);
      await addToCart(tester, p);
      await tapButton(tester);
      expect(find.text('Принтер не выбран — образец не напечатан'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('Chekdagi "chegirma" summasi (57 va 80 mm bir xil)', () {
    test('qator chegirmasi soniga ko\'paytiriladi (2 × 2 500 = 5 000)', () {
      final choy = makeSoldItem(price: 22500, realPrice: 25000, value: 2);
      choy.discount.add(disc(2500));
      expect(PrintSoldApi.paperDiscount([choy]), 5000);
    });

    test('discount yo\'q bo\'lsa singleDiscount × soni', () {
      final r = makeSoldItem(price: 9000, value: 3, singleDiscount: 1000);
      expect(PrintSoldApi.paperDiscount([r]), 3000);
    });

    test('chegirmasiz qatorlar 0', () {
      expect(PrintSoldApi.paperDiscount([makeSoldItem(value: 5)]), 0);
    });
  });
}
