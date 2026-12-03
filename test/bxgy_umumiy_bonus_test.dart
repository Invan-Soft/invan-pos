// Buy X Get Y — bitta tekin mahsulotni bir nechta ALOHIDA chegirma beradi.
//
// Holat (2026-12-03, DEV): "Oq atirgul olsa loyqa suv tekin", "Farida 505 olsa
// loyqa suv tekin" — ikkita alohida aksiya. Savat: Farida 1 + Oq atirgul 1 +
// loyqa suv 2 → kassa faqat 1 ta suvni tekin qilardi (50%). Sabab: har aksiya
// suv qatorini noldan qayta hisoblardi, oxirgisi oldingisini bosib ketardi;
// chegirma yozuvlari esa har biri to'liq summani da'vo qilardi.
//
// Qoida: har aksiya o'z ulushini beradi, ulushlar YIG'ILADI:
//   A, B, C dan bittadan → 3 ta X tekin;
//   A, B, C dan 3 tadan: isRepeatable=true → 9 ta X, false → 3 ta X;
//   tekin X savatdagidan ko'p bo'lsa — savatdagi hammasi tekin, ko'p emas;
//   savatda ortiqcha X bo'lsa — ortig'i to'lanadi.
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

const kA = 'farida-505';
const kB = 'oq-atirgul';
const kC = 'qizil-atirgul';
const kX = 'loyqa-suv';
const kY = 'chips';

const prices = <String, double>{
  kA: 12600,
  kB: 7000,
  kC: 9000,
  kX: 150000,
  kY: 6000,
};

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
  required List<String> buy,
  String get = kX,
  int buyAmount = 1,
  int getAmount = 1,
  bool repeatable = false,
}) {
  return DiscountItem(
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
      productsToBuy: [for (final b in buy) ProductsToBuy(id: b, name: b)],
      buyProductsAmount: buyAmount,
      productToGet: ProductsToGet(id: get, name: get),
      getProductsAmount: getAmount,
    ),
  );
}

/// A→X, B→X, C→X — har biri "1 olsa 1 tekin".
List<DiscountItem> threeToX({bool repeatable = false}) => [
      bxgy('A→X', buy: [kA], repeatable: repeatable),
      bxgy('B→X', buy: [kB], repeatable: repeatable),
      bxgy('C→X', buy: [kC], repeatable: repeatable),
    ];

Future<void> seed(List<DiscountItem> discounts) async {
  final box = HiveBoxes.getDiscounts();
  await box.clear();
  await box.addAll(discounts);
}

/// Savat qatori: (productId, son).
MapEntry<String, double> L(String id, num qty) => MapEntry(id, qty.toDouble());

/// Savat: har juftlik alohida qator.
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

OrderingProvider4 apply(OrderingProvider4 p) {
  p.findFreeProducts();
  p.useFreeProducts();
  return p;
}

List<ReceiptModelSoldItem4> linesOf(OrderingProvider4 p, String id) =>
    p.getCurrentClient.orderedProducts.where((e) => e.productId == id).toList();

/// Mahsulot qatorlaridagi tekin dona soni (narx farqidan).
double freeQty(OrderingProvider4 p, String id) => linesOf(p, id).fold(
    0.0, (s, e) => s + (e.realPrice - e.price) * e.value / e.realPrice);

/// Mahsulot qatorlari uchun to'lanadigan summa.
double paid(OrderingProvider4 p, String id) =>
    linesOf(p, id).fold(0.0, (s, e) => s + e.price * e.value);

/// Serverga ketadigan chegirma yozuvlari yig'indisi (toJson → discounts).
double serverDiscountSum(OrderingProvider4 p, String id) =>
    linesOf(p, id).fold(0.0, (s, e) {
      final ds = (e.toJson()['discounts'] as List).cast<Map<String, dynamic>>();
      return s + ds.fold<double>(0, (a, d) => a + (d['value'] as num));
    });

/// Chegirma ID → shu chegirma yozuvlari yig'indisi.
Map<String, double> recordsById(OrderingProvider4 p, String id) {
  final out = <String, double>{};
  for (final e in linesOf(p, id)) {
    for (final d in e.productDiscount) {
      out[d.idd] = (out[d.idd] ?? 0) + d.total;
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('bxgy_umumiy_bonus_test');
    await Pref.setString(PrefKeys.storeId, kStoreId);
  });
  tearDownAll(tearDownPosTestEnv);

  setUp(() {
    ItemsSingleton.products = [for (final id in prices.keys) product(id)];
  });
  tearDown(() => HiveBoxes.getDiscounts().clear());

  final x = prices[kX]!;

  group('Bir nechta aksiya → bitta tekin mahsulot (isRepeatable=false)', () {
    test('DEV holati: Farida + Oq atirgul + 2 suv → ikkala suv tekin', () async {
      await seed([
        bxgy('Oq atirgul→suv', buy: [kB]),
        bxgy('Farida→suv', buy: [kA]),
      ]);
      final p = apply(cart([L(kA, 1), L(kX, 2), L(kB, 1)]));

      expect(freeQty(p, kX), closeTo(2, 1e-9));
      expect(paid(p, kX), closeTo(0, 1e-6));
      // A va B o'zi to'lanadi
      expect(paid(p, kA), closeTo(prices[kA]!, 1e-6));
      expect(paid(p, kB), closeTo(prices[kB]!, 1e-6));
      // Har aksiya faqat o'z ulushini yozadi, yig'indi = haqiqiy chegirma
      expect(recordsById(p, kX), {
        'Oq atirgul→suv': closeTo(x, 1e-6),
        'Farida→suv': closeTo(x, 1e-6),
      });
      expect(serverDiscountSum(p, kX), closeTo(2 * x, 1e-6));
    });

    test('A, B, C dan bittadan + 3 X → 3 ta X tekin', () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 3)]));

      expect(freeQty(p, kX), closeTo(3, 1e-9));
      expect(paid(p, kX), closeTo(0, 1e-6));
      expect(serverDiscountSum(p, kX), closeTo(3 * x, 1e-6));
      expect(recordsById(p, kX).keys, unorderedEquals(['A→X', 'B→X', 'C→X']));
    });

    test('Savatda X kam (2): ikkalasi tekin, ortiqcha tekin "qarz" yo\'q',
        () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 2)]));

      expect(freeQty(p, kX), closeTo(2, 1e-9));
      expect(paid(p, kX), closeTo(0, 1e-6));
      // Faqat berilgan 2 ta uchun yozuv — 3-aksiya hech narsa da'vo qilmaydi
      expect(serverDiscountSum(p, kX), closeTo(2 * x, 1e-6));
      expect(recordsById(p, kX).length, 2);
    });

    test('Savatda X ko\'p (5): 3 tasi tekin, 2 tasi to\'lanadi', () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 5)]));

      expect(freeQty(p, kX), closeTo(3, 1e-9));
      expect(paid(p, kX), closeTo(2 * x, 1e-6));
      expect(serverDiscountSum(p, kX), closeTo(3 * x, 1e-6));
    });

    test('A, B, C dan 3 tadan, isRepeatable=false → faqat 3 ta X tekin',
        () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 3), L(kB, 3), L(kC, 3), L(kX, 9)]));

      expect(freeQty(p, kX), closeTo(3, 1e-9));
      expect(paid(p, kX), closeTo(6 * x, 1e-6));
      expect(serverDiscountSum(p, kX), closeTo(3 * x, 1e-6));
    });

    test('Faqat A → 1 ta X (bitta aksiya xulqi o\'zgarmagan)', () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 1), L(kX, 2)]));

      expect(freeQty(p, kX), closeTo(1, 1e-9));
      expect(paid(p, kX), closeTo(x, 1e-6));
      expect(recordsById(p, kX), {'A→X': closeTo(x, 1e-6)});
    });

    test('X yolg\'iz — tekin yo\'q', () async {
      await seed(threeToX());
      final p = apply(cart([L(kX, 2)]));

      expect(freeQty(p, kX), closeTo(0, 1e-9));
      expect(linesOf(p, kX).single.productDiscount, isEmpty);
    });

    test('B savatdan o\'chirilsa (red-delete) — tekin X bittaga kamayadi',
        () async {
      await seed(threeToX());
      final p = apply(cart([L(kA, 1), L(kB, 1), L(kC, 1), L(kX, 3)]));
      expect(freeQty(p, kX), closeTo(3, 1e-9));

      linesOf(p, kB).single.isDeleted = true;
      apply(p);

      expect(freeQty(p, kX), closeTo(2, 1e-9));
      expect(paid(p, kX), closeTo(x, 1e-6));
      expect(recordsById(p, kX).keys, unorderedEquals(['A→X', 'C→X']));
      expect(serverDiscountSum(p, kX), closeTo(2 * x, 1e-6));
    });

    test('X alohida qatorlarda (markirovka kabi, 3 × 1) — har qator tekin, '
        'har qatorda bitta aksiya yozuvi', () async {
      await seed(threeToX());
      final p = apply(cart([
        L(kA, 1),
        L(kB, 1),
        L(kC, 1),
        L(kX, 1),
        L(kX, 1),
        L(kX, 1),
      ]));

      final xs = linesOf(p, kX);
      expect(xs.every((e) => e.price == 0), isTrue);
      expect(xs.map((e) => e.productDiscount.length), everyElement(1));
      expect(
        xs.map((e) => e.productDiscount.single.idd).toSet(),
        {'A→X', 'B→X', 'C→X'},
      );
      expect(serverDiscountSum(p, kX), closeTo(3 * x, 1e-6));
    });
  });

  group('isRepeatable=true', () {
    test('A, B, C dan 3 tadan + 9 X → 9 ta X tekin', () async {
      await seed(threeToX(repeatable: true));
      final p = apply(cart([L(kA, 3), L(kB, 3), L(kC, 3), L(kX, 9)]));

      expect(freeQty(p, kX), closeTo(9, 1e-9));
      expect(paid(p, kX), closeTo(0, 1e-6));
      expect(recordsById(p, kX), {
        'A→X': closeTo(3 * x, 1e-6),
        'B→X': closeTo(3 * x, 1e-6),
        'C→X': closeTo(3 * x, 1e-6),
      });
    });

    test('A, B, C dan 3 tadan + 12 X → 9 tekin, 3 to\'lanadi', () async {
      await seed(threeToX(repeatable: true));
      final p = apply(cart([L(kA, 3), L(kB, 3), L(kC, 3), L(kX, 12)]));

      expect(freeQty(p, kX), closeTo(9, 1e-9));
      expect(paid(p, kX), closeTo(3 * x, 1e-6));
      expect(serverDiscountSum(p, kX), closeTo(9 * x, 1e-6));
    });

    test('Aralash: A→X takrorlanadi, B→X takrorlanmaydi; A 2, B 2 → 3 tekin',
        () async {
      await seed([
        bxgy('A→X', buy: [kA], repeatable: true),
        bxgy('B→X', buy: [kB]),
      ]);
      final p = apply(cart([L(kA, 2), L(kB, 2), L(kX, 10)]));

      expect(freeQty(p, kX), closeTo(3, 1e-9));
      expect(paid(p, kX), closeTo(7 * x, 1e-6));
      expect(recordsById(p, kX), {
        'A→X': closeTo(2 * x, 1e-6),
        'B→X': closeTo(x, 1e-6),
      });
    });

    test('2 olsa 2 tekin, A dan 3 ta → 2 ta tekin (chala to\'plam berilmaydi)',
        () async {
      await seed([
        bxgy('A2→X2', buy: [kA], buyAmount: 2, getAmount: 2, repeatable: true),
      ]);
      final p = apply(cart([L(kA, 3), L(kX, 5)]));

      // Ilgari (get * son / buy).toInt() = 2 * 1.5 = 3 ta berardi.
      expect(freeQty(p, kX), closeTo(2, 1e-9));
    });

    test('2 olsa 1 tekin, A dan 5 ta → 2 ta tekin (o\'zgarmagan)', () async {
      await seed([
        bxgy('A2→X1', buy: [kA], buyAmount: 2, repeatable: true),
      ]);
      final p = apply(cart([L(kA, 5), L(kX, 5)]));

      expect(freeQty(p, kX), closeTo(2, 1e-9));
    });

    test('Bitta aksiyada A VA B (ikkalasi shart): A 3, B 1 → 1 ta tekin '
        '(eng kam to\'plam)', () async {
      await seed([
        // Ro'yxat tartibi ataylab: oxirgisi A (3 ta). Ilgari ro'yxatning
        // OXIRGI mahsuloti soni olinardi → 3 ta tekin chiqardi.
        bxgy('BA→X', buy: [kB, kA], repeatable: true),
      ]);
      final p = apply(cart([L(kA, 3), L(kB, 1), L(kX, 5)]));

      expect(freeQty(p, kX), closeTo(1, 1e-9));
    });
  });

  group('Boshqa holatlar ta\'sirlanmagan', () {
    test('Har xil tekin mahsulot: A→X va B→Y mustaqil', () async {
      await seed([
        bxgy('A→X', buy: [kA]),
        bxgy('B→Y', buy: [kB], get: kY),
      ]);
      final p = apply(cart([L(kA, 1), L(kB, 1), L(kX, 1), L(kY, 1)]));

      expect(freeQty(p, kX), closeTo(1, 1e-9));
      expect(freeQty(p, kY), closeTo(1, 1e-9));
      expect(recordsById(p, kX), {'A→X': closeTo(x, 1e-6)});
      expect(recordsById(p, kY), {'B→Y': closeTo(prices[kY]!, 1e-6)});
    });

    test('Bitta A ikki xil sovg\'a beradi (A→X, A→Y) — ikkalasi tekin',
        () async {
      await seed([
        bxgy('A→X', buy: [kA]),
        bxgy('A→Y', buy: [kA], get: kY),
      ]);
      final p = apply(cart([L(kA, 1), L(kX, 1), L(kY, 1)]));

      expect(freeQty(p, kX), closeTo(1, 1e-9));
      expect(freeQty(p, kY), closeTo(1, 1e-9));
    });

    test('Bitta aksiyada A VA B (isRepeatable=false): faqat A bo\'lsa — '
        'tekin yo\'q', () async {
      await seed([bxgy('AB→X', buy: [kA, kB])]);
      final p = apply(cart([L(kA, 1), L(kX, 1)]));

      expect(freeQty(p, kX), closeTo(0, 1e-9));
    });
  });
}
