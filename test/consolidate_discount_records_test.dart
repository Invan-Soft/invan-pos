// Chek saqlanishida (consolidateSoldItems) bir mahsulot qatorlari bitta
// qatorga birlashadi: markirovkada har KM alohida qator, blok + dona.
//
// Ilgari narx, KM va chegirma summasi to'g'ri qo'shilardi, lekin aksiya
// yozuvlaridan (productDiscount → serverga `discounts`) faqat BIRINCHI
// qatorniki qolardi. DEV EC6 (2026-12-03): Montella Daily 5 KM, 4 tekin,
// chegirma 12 000 — serverga faqat `sdfsdsdf: 3000` ketgan.
//
// Endi: hamma qatorlarning yozuvlari qo'shiladi, bir aksiyaniki bitta yozuvga
// yig'iladi (summa qo'shiladi). Bitta qatorli mahsulotga tegilmaydi.
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/changes/models/product_discount_model.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/features/get_discounts/model/discounts_response.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/singleton/receipt_singleton_4.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';

import 'support/epay_fixtures.dart';
import 'support/provider_harness.dart';

const kStoreId = 'shop-1';
const gGroupBuyXGetY = '86951e75-960f-45d7-9505-9b9cd2ce17a7';
const gTypeBuyXGetY = 'a9f3ceb1-4fa3-4f71-ab81-00889e26616b';
const gTypePercent = 'e908c52f-0000-0000-0000-000000000000';

const kSweet = 'montella-sweet';
const kHydro = 'hydrolife';
const kDaily = 'montella-daily';
const prices = <String, double>{kSweet: 2950, kHydro: 1850, kDaily: 3000};

ProductDiscountModel rec(String id, double total,
        {String type = 'Buy X Get Y', double value = 100}) =>
    ProductDiscountModel(
      idd: id,
      typeId: type == 'Buy X Get Y' ? gGroupBuyXGetY : gTypePercent,
      typeName: type,
      name: 'aksiya-$id',
      value: value,
      total: total,
    );

ReceiptModelSoldItem4 row(String productId, double value,
    {double? price, double? realPrice, String? mark, List<ProductDiscountModel> d = const []}) {
  final r = makeSoldItem(
    productId: productId,
    name: productId,
    price: price ?? prices[productId] ?? 1000,
    realPrice: realPrice,
    value: value,
    marking: mark != null,
    mark: mark,
  );
  r.productDiscount.addAll(d);
  return r;
}

ReceiptModel4 consolidate(List<ReceiptModelSoldItem4> rows) =>
    ReceiptSingleton4.consolidateSoldItems(receiptOf(rows, const []));

ReceiptModelSoldItem4 lineOf(ReceiptModel4 r, String productId) =>
    r.soldItemList.singleWhere((e) => e.productId == productId);

/// Serverga ketadigan `discounts`: nom → summa.
Map<String, double> wireDiscounts(ReceiptModelSoldItem4 line) => {
      for (final d in (line.toJson()['discounts'] as List)
          .cast<Map<String, dynamic>>())
        d['discount_name'] as String: (d['value'] as num).toDouble(),
    };

ItemModel product(String id) {
  final m = ItemModel();
  m.id = id;
  m.name = id;
  m.shopPrices = ShopPrices(
    shID: ShID(
      shopId: kStoreId,
      shopPriceTiers: [ShopPriceTiers(minQuantity: 1, retailPrice: prices[id]!)],
    ),
  );
  return m;
}

DiscountItem bxgy(String id, String buy, {bool rep = true}) => DiscountItem(
      id: id,
      name: id,
      displayName: id,
      discountGroupType: DiscountGroupType(id: gGroupBuyXGetY),
      discountType: DiscountType(id: gTypeBuyXGetY),
      isExpirable: false,
      isForAllClients: true,
      isRepeatable: rep,
      shopIds: [ShopIds(id: kStoreId)],
      buyXGetY: BuyXGetY(
        productsToBuy: [ProductsToBuy(id: buy, name: buy)],
        buyProductsAmount: 1,
        productToGet: ProductsToGet(id: kDaily, name: kDaily),
        getProductsAmount: 1,
      ),
    );

OrderingProvider4 refresh(OrderingProvider4 p) {
  p.findFreeProducts();
  p.useFreeProducts();
  p.useFreeGiftProducts();
  p.useBuyXGetXProducts();
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mergeDiscountRecords', () {
    test('bir aksiya bir necha yozuvda — bitta yozuv, summa qo\'shiladi, '
        'tartib birinchi uchrash bo\'yicha', () {
      final out = ReceiptSingleton4.mergeDiscountRecords([
        rec('a', 3000),
        rec('b', 3000),
        rec('b', 3000),
        rec('c', 3000),
      ]);
      expect(out.map((e) => e.idd), ['a', 'b', 'c']);
      expect(out.map((e) => e.total), [3000, 6000, 3000]);
      expect(out[1].name, 'aksiya-b');
      expect(out[1].typeName, 'Buy X Get Y');
      expect(out[1].id, 0, reason: 'yangi yozuv — saqlashda put qilinadi');
    });

    test('yagona yozuv — asl obyekt qaytadi', () {
      final a = rec('a', 500);
      expect(ReceiptSingleton4.mergeDiscountRecords([a]).single, same(a));
    });

    test('idd bo\'sh — nom bo\'yicha guruhlanadi', () {
      ProductDiscountModel noId(String name, double t) => ProductDiscountModel(
          idd: '', typeId: '', typeName: 'x', name: name, value: 0, total: t);
      final out = ReceiptSingleton4.mergeDiscountRecords(
          [noId('n1', 10), noId('n1', 15), noId('n2', 7)]);
      expect({for (final d in out) d.name: d.total}, {'n1': 25, 'n2': 7});
    });
  });

  group('consolidateSoldItems — aksiya yozuvlari', () {
    test('EC6: 5 KM qator, 4 tekin (3 aksiya) — serverga 3 aksiya, jami 12 000',
        () {
      final r = consolidate([
        row(kDaily, 1, price: 0, realPrice: 3000, mark: 'km1', d: [rec('sdfsdsdf', 3000)]),
        row(kDaily, 1, price: 0, realPrice: 3000, mark: 'km2', d: [rec('zsdfd', 3000)]),
        row(kDaily, 1, price: 0, realPrice: 3000, mark: 'km3', d: [rec('zsdfd', 3000)]),
        row(kDaily, 1, price: 0, realPrice: 3000, mark: 'km4', d: [rec('sadas', 3000)]),
        row(kDaily, 1, mark: 'km5'),
        row(kHydro, 2),
        row(kSweet, 1),
      ]);

      final daily = lineOf(r, kDaily);
      expect(daily.value, 5);
      expect(daily.price, 600);
      expect(daily.mark!.split('\n'), ['km1', 'km2', 'km3', 'km4', 'km5']);
      expect(wireDiscounts(daily), {
        'aksiya-sdfsdsdf': 3000,
        'aksiya-zsdfd': 6000,
        'aksiya-sadas': 3000,
      });
      final sum = wireDiscounts(daily).values.fold<double>(0, (s, v) => s + v);
      expect(sum, (daily.realPrice - daily.price) * daily.value,
          reason: 'aksiyalar summasi = haqiqiy chegirma');
      expect(wireDiscounts(lineOf(r, kHydro)), isEmpty);
    });

    test('foizli chegirma har KM qatorida — bitta yozuv, 3 qator summasi', () {
      final r = consolidate([
        for (var i = 0; i < 3; i++)
          row(kDaily, 1,
              price: 2700,
              realPrice: 3000,
              mark: 'km$i',
              d: [rec('foiz10', 300, type: 'Percentage', value: 10)]),
      ]);
      final daily = lineOf(r, kDaily);
      expect(daily.productDiscount.single.total, 900);
      expect(daily.productDiscount.single.value, 10);
      expect(wireDiscounts(daily), {'aksiya-foiz10': 900});
    });

    test('tekin yozuvi birinchi qatorda EMAS (avval pulli KM) — yo\'qolmaydi',
        () {
      final r = consolidate([
        row(kDaily, 1, mark: 'km1'),
        row(kDaily, 1, mark: 'km2'),
        row(kDaily, 1, price: 0, realPrice: 3000, mark: 'km3', d: [rec('x', 3000)]),
      ]);
      expect(wireDiscounts(lineOf(r, kDaily)), {'aksiya-x': 3000});
    });

    test('bitta qatorli mahsulot — yozuvlar o\'sha obyektlar, o\'zgarmaydi', () {
      final a = rec('a', 150000);
      final b = rec('b', 150000);
      final r = consolidate([
        row(kDaily, 7, price: 3000 * 5 / 7, realPrice: 3000, d: [a, b]),
        row(kHydro, 1),
      ]);
      final daily = lineOf(r, kDaily);
      expect(daily.productDiscount.length, 2);
      expect(daily.productDiscount[0], same(a));
      expect(daily.productDiscount[1], same(b));
    });

    test('blok qatori + dona qatori — yozuvlar birlashadi', () {
      final box = row(kDaily, 1,
          price: 36000 - 3000, realPrice: 36000, d: [rec('x', 3000)]);
      box
        ..saleType = 2
        ..boxValue = 12
        ..boxQuantity = 1;
      final r = consolidate([
        box,
        row(kDaily, 2, price: 1500, realPrice: 3000, d: [rec('x', 3000)]),
      ]);
      final daily = lineOf(r, kDaily);
      expect(daily.value, 14);
      expect(wireDiscounts(daily), {'aksiya-x': 6000});
      expect((daily.realPrice - daily.price) * daily.value, closeTo(6000, 1e-6));
    });

    test('turli mahsulotlar yozuvlari aralashmaydi', () {
      final r = consolidate([
        row(kDaily, 1, mark: 'k1', d: [rec('x', 100)]),
        row(kHydro, 1, d: [rec('x', 200)]),
        row(kDaily, 1, mark: 'k2', d: [rec('x', 100)]),
      ]);
      expect(wireDiscounts(lineOf(r, kDaily)), {'aksiya-x': 200});
      expect(wireDiscounts(lineOf(r, kHydro)), {'aksiya-x': 200});
    });
  });

  group('Savat → chek (to\'liq oqim, markirovka)', () {
    setUpAll(() async {
      await setUpPosTestEnv('consolidate_discount_records_test');
      await Pref.setString(PrefKeys.storeId, kStoreId);
    });
    tearDownAll(tearDownPosTestEnv);
    setUp(() => ItemsSingleton.products = [
          product(kSweet),
          product(kHydro),
          product(kDaily),
        ]);
    tearDown(() => HiveBoxes.getDiscounts().clear());

    Future<ReceiptModelSoldItem4> sale(
        List<DiscountItem> discounts, List<ReceiptModelSoldItem4> rows) async {
      final box = HiveBoxes.getDiscounts();
      await box.clear();
      await box.addAll(discounts);
      final p = freshProvider();
      p.getCurrentClient.orderedProducts.addAll(rows);
      refresh(p);
      final live = p.getCurrentClient.orderedProducts
          .where((e) => !(e.isDeleted ?? false))
          .toList();
      return lineOf(consolidate(live), kDaily);
    }

    test('EC6 holati: Sweet 1, Hydrolife 2, Daily 5 KM; uchala aksiya '
        'takrorlanadi → 4 tekin, serverga 3 aksiya = 12 000', () async {
      final daily = await sale([
        bxgy('sdfsdsdf', kSweet),
        bxgy('zsdfd', kHydro),
        bxgy('sadas', kDaily),
      ], [
        for (var i = 1; i <= 5; i++) row(kDaily, 1, mark: 'km$i'),
        row(kHydro, 2),
        row(kSweet, 1),
      ]);
      expect(daily.value, 5);
      expect(daily.price, 600);
      expect(wireDiscounts(daily), {
        'sdfsdsdf': 3000,
        'zsdfd': 6000,
        'sadas': 3000,
      });
    });

    test('faqat "1+1" takrorlanadi, 4 KM → 2 tekin, bitta yozuv 6 000',
        () async {
      final daily = await sale([bxgy('1+1', kDaily)], [
        for (var i = 1; i <= 4; i++) row(kDaily, 1, mark: 'km$i'),
      ]);
      expect(daily.price, 1500);
      expect(wireDiscounts(daily), {'1+1': 6000});
    });

    test('aralash: Sweet oddiy, Daily KM, takrorlanmaydi — 1 tekin', () async {
      final daily = await sale([bxgy('s', kSweet, rep: false)], [
        for (var i = 1; i <= 3; i++) row(kDaily, 1, mark: 'km$i'),
        row(kSweet, 3),
      ]);
      expect(daily.value, 3);
      expect(wireDiscounts(daily), {'s': 3000});
      expect((daily.realPrice - daily.price) * daily.value, closeTo(3000, 1e-6));
    });
  });
}
