// Aralash bonus: X ni ham BOSHQA mahsulotlar ("A olsa X tekin", "B olsa X
// tekin", "C olsa X tekin"), ham X ning O'ZI ("X olsa X tekin") beradi.
//
// Qoida (2026-12-03, foydalanuvchi bilan kelishilgan):
//   1. Avval A/B/C ulushlari (savatdagi X soni bilan cheklanadi).
//   2. "X olsa X tekin" faqat PULGA olingan qolgan X lar bo'yicha — tekin
//      berilgan X "sotib olingan" hisoblanmaydi.
// Misol: A, B, C dan bittadan → 3 fanta tekin; yana 4 fanta (2 pulli + 2 tekin,
// "1 olsa 1 tekin" takrorlanadi) → jami 7 fanta: 5 tekin, 2 pulli.
//
// "X olsa X tekin" admin panelda ikki xil yaratilishi mumkin — ikkalasi ham
// tekshiriladi:
//   V1 — Buy X Get Y, sotib olinadigan = tekin = X;
//   V2 — alohida Buy X Get X turi.
//
// Ilgari: X soni qancha bo'lmasin faqat 1 ta X tekin bo'lardi, yozuvlar
// ko'payardi (Buy X Get X X qatorini oxirida qayta yozardi).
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
const gGroupBuyXGetY = '86951e75-960f-45d7-9505-9b9cd2ce17a7';
const gTypeBuyXGetY = 'a9f3ceb1-4fa3-4f71-ab81-00889e26616b';
const gGroupBuyXGetX = '316b623e-3bb7-43e2-b6d5-1028c927caba';
const gTypeBuyXGetX = '90d1f774-44bd-49be-9bbf-2e9a44558377';

const kA = 'kola';
const kB = 'sprayt';
const kC = 'mirinda';
const kX = 'fanta';

const prices = <String, double>{kA: 10000, kB: 9000, kC: 8500, kX: 8000};
const x = 8000.0;
const kSelf = 'X→X';

ItemModel product(String id) {
  final m = ItemModel();
  m.id = id;
  m.name = id;
  m.shopPrices = ShopPrices(
    shID: ShID(
      shopId: kStoreId,
      shopPriceTiers: [
        ShopPriceTiers(minQuantity: 1, retailPrice: prices[id]!),
      ],
    ),
  );
  return m;
}

DiscountItem bxgy(
  String id, {
  required String buy,
  String get = kX,
  int buyAmount = 1,
  int getAmount = 1,
  bool repeatable = false,
}) =>
    DiscountItem(
      id: id,
      name: id,
      displayName: id,
      discountGroupType: DiscountGroupType(id: gGroupBuyXGetY),
      discountType: DiscountType(id: gTypeBuyXGetY),
      isExpirable: false,
      isForAllClients: true,
      isRepeatable: repeatable,
      shopIds: [ShopIds(id: kStoreId)],
      buyXGetY: BuyXGetY(
        productsToBuy: [ProductsToBuy(id: buy, name: buy)],
        buyProductsAmount: buyAmount,
        productToGet: ProductsToGet(id: get, name: get),
        getProductsAmount: getAmount,
      ),
    );

DiscountItem bxgx(
  String id, {
  required String product,
  int buyAmount = 1,
  int getAmount = 1,
  bool repeatable = false,
}) =>
    DiscountItem(
      id: id,
      name: id,
      displayName: id,
      discountGroupType: DiscountGroupType(id: gGroupBuyXGetX),
      discountType: DiscountType(id: gTypeBuyXGetX),
      isExpirable: false,
      isForAllClients: true,
      isRepeatable: repeatable,
      shopIds: [ShopIds(id: kStoreId)],
      buyXGetX: BuyXGetX(
        productsToBuy: [ProductsToBuy(id: product, name: product)],
        buyProductsAmount: buyAmount,
        getProductsAmount: getAmount,
      ),
    );

/// "X olsa X tekin" — variantga qarab Buy X Get Y (V1) yoki Buy X Get X (V2).
typedef SelfRule = DiscountItem Function({
  int buyAmount,
  int getAmount,
  bool repeatable,
});

final variants = <String, SelfRule>{
  'V1 (Buy X Get Y, X→X)': ({int buyAmount = 1, int getAmount = 1,
          bool repeatable = false}) =>
      bxgy(kSelf,
          buy: kX,
          buyAmount: buyAmount,
          getAmount: getAmount,
          repeatable: repeatable),
  'V2 (Buy X Get X)': ({int buyAmount = 1, int getAmount = 1,
          bool repeatable = false}) =>
      bxgx(kSelf,
          product: kX,
          buyAmount: buyAmount,
          getAmount: getAmount,
          repeatable: repeatable),
};

/// A→X, B→X, C→X (1+1).
List<DiscountItem> abc({bool repeatable = false}) => [
      bxgy('A→X', buy: kA, repeatable: repeatable),
      bxgy('B→X', buy: kB, repeatable: repeatable),
      bxgy('C→X', buy: kC, repeatable: repeatable),
    ];

Future<void> seed(List<DiscountItem> discounts) async {
  final box = HiveBoxes.getDiscounts();
  await box.clear();
  await box.addAll(discounts);
}

MapEntry<String, double> L(String id, num qty) => MapEntry(id, qty.toDouble());

OrderingProvider4 cart(List<MapEntry<String, double>> lines) {
  final p = freshProvider();
  for (final l in lines) {
    p.getCurrentClient.orderedProducts.add(
      makeSoldItem(
          productId: l.key, name: l.key, price: prices[l.key]!, value: l.value),
    );
  }
  return p;
}

/// Kassadagi to'liq qayta hisob ketma-ketligi (`refreshDiscountEffects`).
OrderingProvider4 refresh(OrderingProvider4 p) {
  p.findFreeProducts();
  p.useFreeProducts();
  p.useFreeGiftProducts();
  p.useBuyXGetXProducts();
  return p;
}

List<ReceiptModelSoldItem4> linesOf(OrderingProvider4 p, String id) =>
    p.getCurrentClient.orderedProducts
        .where((e) => e.productId == id && !(e.isDeleted ?? false))
        .toList();

double freeQty(OrderingProvider4 p, String id) => linesOf(p, id).fold(
    0.0, (s, e) => s + (e.realPrice - e.price) * e.value / e.realPrice);

double paid(OrderingProvider4 p, String id) =>
    linesOf(p, id).fold(0.0, (s, e) => s + e.price * e.value);

double serverDiscountSum(OrderingProvider4 p, String id) =>
    linesOf(p, id).fold(0.0, (s, e) {
      final ds = (e.toJson()['discounts'] as List).cast<Map<String, dynamic>>();
      return s + ds.fold<double>(0, (a, d) => a + (d['value'] as num));
    });

Map<String, double> recordsById(OrderingProvider4 p, String id) {
  final out = <String, double>{};
  for (final e in linesOf(p, id)) {
    for (final d in e.productDiscount) {
      out[d.idd] = (out[d.idd] ?? 0) + d.total;
    }
  }
  return out;
}

/// Asosiy tekshiruv: tekin / pulli X soni va serverga ketadigan chegirma
/// yig'indisi haqiqiy chegirmaga teng.
void expectX(OrderingProvider4 p, {required num free, required num paidQty}) {
  expect(freeQty(p, kX), closeTo(free, 1e-9), reason: 'tekin X');
  expect(paid(p, kX), closeTo(paidQty * x, 1e-6), reason: 'pulli X');
  expect(serverDiscountSum(p, kX), closeTo(free * x, 1e-6),
      reason: 'serverga chegirma = haqiqiy chegirma');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('bxgy_aralash_bonus_test');
    await Pref.setString(PrefKeys.storeId, kStoreId);
  });
  tearDownAll(tearDownPosTestEnv);

  setUp(() {
    ItemsSingleton.products = [for (final id in prices.keys) product(id)];
  });
  tearDown(() => HiveBoxes.getDiscounts().clear());

  for (final v in variants.entries) {
    final self = v.value;

    group(v.key, () {
      group('"X olsa X tekin" isRepeatable=true', () {
        test('Foydalanuvchi misoli: A, B, C + 7 X → 5 tekin, 2 pulli',
            () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));

          expectX(p, free: 5, paidQty: 2);
          expect(recordsById(p, kX), {
            'A→X': closeTo(x, 1e-6),
            'B→X': closeTo(x, 1e-6),
            'C→X': closeTo(x, 1e-6),
            kSelf: closeTo(2 * x, 1e-6),
          });
        });

        test('3 X → 3 tekin (qolgan X yo\'q, X→X bermaydi)', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 3)]));

          expectX(p, free: 3, paidQty: 0);
          expect(recordsById(p, kX).containsKey(kSelf), isFalse);
        });

        test('4 X → 3 tekin, 1 pulli (qolgan 1 X ning jufti yo\'q)',
            () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 4)]));

          expectX(p, free: 3, paidQty: 1);
        });

        test('5 X → 4 tekin, 1 pulli', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 5)]));

          expectX(p, free: 4, paidQty: 1);
        });

        test('2 X (A/B/C dan kam) → 2 tekin, X→X bermaydi', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 2)]));

          expectX(p, free: 2, paidQty: 0);
          expect(recordsById(p, kX).keys, unorderedEquals(['A→X', 'B→X']));
        });

        test('X→X "2 olsa 1 tekin": A, B, C + 9 X → 3 + 2 = 5 tekin, 4 pulli',
            () async {
          await seed([...abc(), self(buyAmount: 2, repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 9)]));

          expectX(p, free: 5, paidQty: 4);
        });

        test('A/B/C ham takrorlanadi: 3 tadan + 13 X → 9 + 2 = 11 tekin',
            () async {
          await seed([...abc(repeatable: true), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 3), L(kB, 3), L(kC, 3), L(kX, 13)]));

          expectX(p, free: 11, paidQty: 2);
        });

        test('B o\'chirilsa (red-delete): A, C + 7 X → 2 + 2 = 4 tekin',
            () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));
          expectX(p, free: 5, paidQty: 2);

          p.getCurrentClient.orderedProducts
              .firstWhere((e) => e.productId == kB)
              .isDeleted = true;
          refresh(p);

          expectX(p, free: 4, paidQty: 3);
          expect(recordsById(p, kX).containsKey('B→X'), isFalse);
        });

        test('X alohida qatorlarda (7 × 1) → 5 qator tekin, 2 pulli',
            () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([
            L(kA, 1),
            L(kB, 1),
            L(kC, 1),
            for (var i = 0; i < 7; i++) L(kX, 1),
          ]));

          expectX(p, free: 5, paidQty: 2);
          final xs = linesOf(p, kX);
          expect(xs.where((e) => e.price == 0).length, 5);
          expect(xs.where((e) => e.price == x).length, 2);
        });
      });

      group('"X olsa X tekin" isRepeatable=false', () {
        test('A, B, C + 7 X → 3 + 1 = 4 tekin, 3 pulli', () async {
          await seed([...abc(), self()]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));

          expectX(p, free: 4, paidQty: 3);
          expect(recordsById(p, kX)[kSelf], closeTo(x, 1e-6));
        });

        test('5 X → 4 tekin, 1 pulli', () async {
          await seed([...abc(), self()]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 5)]));

          expectX(p, free: 4, paidQty: 1);
        });

        test('4 X → 3 tekin, 1 pulli', () async {
          await seed([...abc(), self()]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 4)]));

          expectX(p, free: 3, paidQty: 1);
        });

        test('A, B, C 3 tadan (takrorlanmaydi) + 9 X → 3 + 1 = 4 tekin',
            () async {
          await seed([...abc(), self()]);
          final p = refresh(cart([L(kA, 3), L(kB, 3), L(kC, 3), L(kX, 9)]));

          expectX(p, free: 4, paidQty: 5);
        });
      });

      group('Barqarorlik va o\'tishlar', () {
        test('Qayta hisob ikki marta — natija o\'zgarmaydi', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));
          refresh(p);
          refresh(p);

          expectX(p, free: 5, paidQty: 2);
          expect(recordsById(p, kX).length, 4);
        });

        test('Aksiyalar tartibi (X→X birinchi) — natija bir xil', () async {
          await seed([self(repeatable: true), ...abc()]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));

          expectX(p, free: 5, paidQty: 2);
        });

        test('Faqat X (A/B/C yo\'q): 4 X → 2 tekin (avvalgi xulq)', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kX, 4)]));

          expectX(p, free: 2, paidQty: 2);
          expect(recordsById(p, kX).keys, [kSelf]);
        });

        test('A, B, C savatdan olib tashlansa — faqat X→X qoladi', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 7)]));
          expectX(p, free: 5, paidQty: 2);

          p.getCurrentClient.orderedProducts
              .removeWhere((e) => e.productId != kX);
          refresh(p);

          // 7 X, "1 olsa 1 tekin" takrorlanadi → 3 tekin
          expectX(p, free: 3, paidQty: 4);
          expect(recordsById(p, kX).keys, [kSelf]);
        });

        test('Savatga A qo\'shilsa — aralash hisobga o\'tadi', () async {
          await seed([...abc(), self(repeatable: true)]);
          final p = refresh(cart([L(kX, 5)]));
          expectX(p, free: 2, paidQty: 3);

          p.getCurrentClient.orderedProducts.add(
              makeSoldItem(productId: kA, name: kA, price: prices[kA]!, value: 1));
          refresh(p);

          // A → 1 tekin, qolgan 4 X → 2 tekin
          expectX(p, free: 3, paidQty: 2);
        });
      });
    });
  }
}
