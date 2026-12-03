// Buy X Get X — mahsulot bir nechta qatorda (markirovka: har KM alohida qator,
// value=1; yoki blok + dona; yoki bir mahsulot bir necha marta qo'shilgan).
//
// Ilgari (29-task gacha): `useBuyXGetXProducts` ko'p qatorli yo'li
// `gift.getProductAmount` ni tekin soni deb olardi. U esa
// `getBuyXGetXDiscountsOnly` da `forDialogOnly: true` bilan yig'ilgani uchun
// aksiya SOZLAMASI (get) va yozuv `totalQty + 1 >= buy` da paydo bo'ladi:
//   "2 olsa 1 tekin", 2 qator → 1 tekin (0 bo'lishi kerak — do'kon zarari);
//   takrorlanadigan aksiya — qator qancha bo'lmasin 1 tekin.
// Blok cheklovi `buy` ni ikki marta olardi (get == buy faraz).
//
// Endi: tekin = jami dona bo'yicha (isRepeatable: floor(jami/(buy+get))*get,
// aks holda jami >= buy+get bo'lsa get) — bitta qatordagi bilan bir xil.
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/features/get_discounts/model/discounts_response.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';

import 'support/provider_harness.dart';

const kStoreId = 'shop-1';
const kX = 'suv';
const kUnit = 5000.0;
const kBoxValue = 12;
const gGroupBuyXGetX = '316b623e-3bb7-43e2-b6d5-1028c927caba';
const gTypeBuyXGetX = '90d1f774-44bd-49be-9bbf-2e9a44558377';

ItemModel product() {
  final m = ItemModel();
  m.id = kX;
  m.name = kX;
  m.shopPrices = ShopPrices(
    shID: ShID(
      shopId: kStoreId,
      shopPriceTiers: [ShopPriceTiers(minQuantity: 1, retailPrice: kUnit)],
    ),
  );
  return m;
}

DiscountItem bxgx({required int buy, required int get, bool rep = false}) =>
    DiscountItem(
      id: 'bxgx',
      name: 'bxgx',
      displayName: '$buy olsa $get tekin',
      discountGroupType: DiscountGroupType(id: gGroupBuyXGetX),
      discountType: DiscountType(id: gTypeBuyXGetX),
      isExpirable: false,
      isForAllClients: true,
      isRepeatable: rep,
      shopIds: [ShopIds(id: kStoreId)],
      buyXGetX: BuyXGetX(
        productsToBuy: [ProductsToBuy(id: kX, name: kX)],
        buyProductsAmount: buy,
        getProductsAmount: get,
      ),
    );

Future<void> seed(DiscountItem d) async {
  final box = HiveBoxes.getDiscounts();
  await box.clear();
  await box.add(d);
}

ReceiptModelSoldItem4 unitRow(double qty) =>
    makeSoldItem(productId: kX, name: kX, price: kUnit, value: qty);

ReceiptModelSoldItem4 boxRow(int boxes) {
  final r = makeSoldItem(
      productId: kX, name: kX, price: kUnit * kBoxValue, value: boxes.toDouble());
  r.saleType = 2;
  r.boxValue = kBoxValue;
  return r;
}

/// [n] ta alohida qator, har biri 1 dona (markirovka kabi).
OrderingProvider4 singles(int n) {
  final p = freshProvider();
  for (var i = 0; i < n; i++) {
    p.getCurrentClient.orderedProducts.add(unitRow(1));
  }
  return p;
}

OrderingProvider4 rows(List<ReceiptModelSoldItem4> r) {
  final p = freshProvider();
  p.getCurrentClient.orderedProducts.addAll(r);
  return p;
}

OrderingProvider4 refresh(OrderingProvider4 p) {
  p.findFreeProducts();
  p.useFreeProducts();
  p.useFreeGiftProducts();
  p.useBuyXGetXProducts();
  return p;
}

List<ReceiptModelSoldItem4> live(OrderingProvider4 p) => p
    .getCurrentClient.orderedProducts
    .where((e) => !(e.isDeleted ?? false))
    .toList();

double _qty(ReceiptModelSoldItem4 e) =>
    e.saleType == 2 ? e.value * e.boxValue : e.value.toDouble();

/// Tekin dona soni (narx farqidan, blok donaga yoyiladi).
double freeQty(OrderingProvider4 p) => live(p).fold(
    0.0, (s, e) => s + (e.realPrice - e.price) / e.realPrice * _qty(e));

double serverDiscount(OrderingProvider4 p) => live(p).fold(0.0, (s, e) {
      final ds = (e.toJson()['discounts'] as List).cast<Map<String, dynamic>>();
      return s + ds.fold<double>(0, (a, d) => a + (d['value'] as num));
    });

/// Tekin soni va serverga ketadigan chegirma = haqiqiy chegirma.
void expectFree(OrderingProvider4 p, num free) {
  expect(freeQty(p), closeTo(free, 1e-9), reason: 'tekin dona');
  expect(serverDiscount(p), closeTo(free * kUnit, 1e-6),
      reason: 'serverga chegirma = haqiqiy');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('bxgx_kop_qator_test');
    await Pref.setString(PrefKeys.storeId, kStoreId);
  });
  tearDownAll(tearDownPosTestEnv);
  setUp(() => ItemsSingleton.products = [product()]);
  tearDown(() => HiveBoxes.getDiscounts().clear());

  group('Har KM alohida qator (value=1) — takrorlanmaydi', () {
    for (final c in const [
      // buy, get, qatorlar, kutilgan tekin
      [2, 1, 1, 0],
      [2, 1, 2, 0], // ilgari 1 (do'kon zarari)
      [2, 1, 3, 1],
      [2, 1, 6, 1],
      [1, 1, 1, 0],
      [1, 1, 2, 1],
      [1, 1, 4, 1],
      [3, 1, 3, 0],
      [3, 1, 4, 1],
    ]) {
      test('${c[0]} olsa ${c[1]} tekin, ${c[2]} qator → ${c[3]} tekin',
          () async {
        await seed(bxgx(buy: c[0], get: c[1]));
        expectFree(refresh(singles(c[2])), c[3]);
      });
    }
  });

  group('Har KM alohida qator (value=1) — takrorlanadi', () {
    for (final c in const [
      [1, 1, 1, 0],
      [1, 1, 4, 2], // ilgari 1
      [1, 1, 5, 2],
      [1, 1, 8, 4],
      [2, 1, 6, 2], // ilgari 1
      [2, 1, 8, 2],
      [2, 1, 9, 3],
      [2, 2, 8, 4],
      [3, 1, 7, 1],
    ]) {
      test('${c[0]} olsa ${c[1]} tekin, ${c[2]} qator → ${c[3]} tekin',
          () async {
        await seed(bxgx(buy: c[0], get: c[1], rep: true));
        expectFree(refresh(singles(c[2])), c[3]);
      });
    }
  });

  group('Qator olib tashlash / minus (qayta hisob)', () {
    test('1+1 takrorlanadi: 4 → 3 → 2 → 1 qator: 2 → 1 → 1 → 0 tekin, '
        'oxirida yozuv qolmaydi', () async {
      await seed(bxgx(buy: 1, get: 1, rep: true));
      final p = refresh(singles(4));
      expectFree(p, 2);

      for (final expected in [1, 1, 0]) {
        p.getCurrentClient.orderedProducts.removeLast();
        refresh(p);
        expectFree(p, expected);
      }
      expect(live(p).single.productDiscount, isEmpty);
      expect(live(p).single.price, kUnit);
    });

    test('Qatorni minus qilish (value 3 → 1): tekin bekor bo\'ladi', () async {
      await seed(bxgx(buy: 1, get: 1, rep: true));
      final p = rows([unitRow(3), unitRow(1)]);
      refresh(p);
      expectFree(p, 2);

      p.getCurrentClient.orderedProducts.first.value = 1;
      refresh(p);
      expectFree(p, 1);
    });

    test('Red-delete qilingan qator hisobga kirmaydi', () async {
      await seed(bxgx(buy: 1, get: 1, rep: true));
      final p = refresh(singles(4));
      expectFree(p, 2);

      p.getCurrentClient.orderedProducts.last.isDeleted = true;
      refresh(p);
      expectFree(p, 1);
    });

    test('Qayta hisob bir necha marta — natija o\'zgarmaydi', () async {
      await seed(bxgx(buy: 2, get: 1, rep: true));
      final p = refresh(singles(9));
      refresh(p);
      refresh(p);
      expectFree(p, 3);
    });
  });

  group('Aralash qatorlar', () {
    test('3 donalik qator + 2 ta 1 donalik, 1+1 takrorlanadi → 2 tekin',
        () async {
      await seed(bxgx(buy: 1, get: 1, rep: true));
      expectFree(refresh(rows([unitRow(3), unitRow(1), unitRow(1)])), 2);
    });

    test('2 blok alohida qatorda (24 dona), "7+1" takrorlanadi → 3 tekin '
        '(blok cheklovi yetmasa ham tekin yo\'qolmaydi)', () async {
      await seed(bxgx(buy: 7, get: 1, rep: true));
      expectFree(refresh(rows([boxRow(1), boxRow(1)])), 3);
    });

    test('blok (12) + 12 dona, "10+2" takrorlanadi → 4 tekin', () async {
      await seed(bxgx(buy: 10, get: 2, rep: true));
      expectFree(refresh(rows([boxRow(1), unitRow(12)])), 4);
    });

    test('blok (12) + 3 dona, "10+2" takrorlanmaydi → 2 tekin', () async {
      await seed(bxgx(buy: 10, get: 2));
      expectFree(refresh(rows([boxRow(1), unitRow(3)])), 2);
    });
  });

  group('Bitta qator — avvalgidek', () {
    test('8 dona, "2 olsa 1" takrorlanadi → 2 tekin', () async {
      await seed(bxgx(buy: 2, get: 1, rep: true));
      expectFree(refresh(rows([unitRow(8)])), 2);
    });

    test('to\'plam to\'lmagan (3 dona, "3+1") — narx va yozuv tegilmaydi',
        () async {
      await seed(bxgx(buy: 3, get: 1));
      final p = refresh(rows([unitRow(3)]));
      expectFree(p, 0);
      expect(live(p).single.productDiscount, isEmpty);
      expect(live(p).single.price, kUnit);
    });

    test('4 → 3 dona (minus): tekin bekor, yozuv olib tashlanadi', () async {
      await seed(bxgx(buy: 3, get: 1));
      final p = refresh(rows([unitRow(4)]));
      expectFree(p, 1);

      live(p).single.value = 3;
      refresh(p);
      expectFree(p, 0);
      expect(live(p).single.productDiscount, isEmpty);
    });
  });
}
