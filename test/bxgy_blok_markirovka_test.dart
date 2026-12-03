// Buy X Get Y / Buy X Get X — BLOK va MARKIROVKA bilan.
//
// Savat semantikasi:
//   - blok qatori: saleType=2, value=1 (bitta qator = bitta blok), narx = blok
//     narxi (dona × boxValue); blok KM bo'lsa `mark` da;
//   - markirovkali dona: har KM alohida qator, value=1;
//   - aksiya miqdorlari DONA hisobida ("2 blok olsa 1 blok tekin", blok 12
//     dona bo'lsa = 24 olsa 12 tekin).
//
// Har holatda tekshiriladi: tekin dona soni, chegirma summasi, serverga
// ketadigan aksiya yozuvlari (savatda va chek konsolidatsiyasidan keyin).
import 'package:flutter_test/flutter_test.dart';
import 'package:invan2/changes/models/product/item_model.dart';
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
const gGroupBuyXGetX = '316b623e-3bb7-43e2-b6d5-1028c927caba';
const gTypeBuyXGetX = '90d1f774-44bd-49be-9bbf-2e9a44558377';

const kX = 'suv'; // tekin beriladigan, blokda 12 dona
const kA = 'atirgul'; // shart tovari, blokda 6 dona
const kB = 'farida';
const unit = <String, double>{kX: 5000, kA: 7000, kB: 9000};
const boxOf = <String, int>{kX: 12, kA: 6, kB: 10};

ItemModel product(String id) {
  final m = ItemModel();
  m.id = id;
  m.name = id;
  m.shopPrices = ShopPrices(
    shID: ShID(
      shopId: kStoreId,
      shopPriceTiers: [ShopPriceTiers(minQuantity: 1, retailPrice: unit[id]!)],
    ),
  );
  return m;
}

// ---- savat qatorlari ----
ReceiptModelSoldItem4 dona(String id, num qty, {String? km}) => makeSoldItem(
    productId: id,
    name: id,
    price: unit[id]!,
    value: qty.toDouble(),
    marking: km != null,
    mark: km);

ReceiptModelSoldItem4 blok(String id, {String? km}) => makeSoldItem(
      productId: id,
      name: '$id //blok',
      price: unit[id]! * boxOf[id]!,
      value: 1,
      saleType: 2,
      boxValue: boxOf[id]!,
      boxQuantity: 1,
      mark: km,
    );

List<ReceiptModelSoldItem4> bloklar(String id, int n, {bool km = false}) =>
    [for (var i = 0; i < n; i++) blok(id, km: km ? 'bkm-$id-$i' : null)];

List<ReceiptModelSoldItem4> kmDona(String id, int n) =>
    [for (var i = 0; i < n; i++) dona(id, 1, km: 'km-$id-$i')];

// ---- aksiyalar ----
DiscountItem bxgy(String id,
        {required String buy,
        required int buyAmount,
        String get = kX,
        required int getAmount,
        bool rep = false}) =>
    DiscountItem(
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
        buyProductsAmount: buyAmount,
        productToGet: ProductsToGet(id: get, name: get),
        getProductsAmount: getAmount,
      ),
    );

DiscountItem bxgx(String id,
        {String product = kX,
        required int buy,
        required int get,
        bool rep = false}) =>
    DiscountItem(
      id: id,
      name: id,
      displayName: id,
      discountGroupType: DiscountGroupType(id: gGroupBuyXGetX),
      discountType: DiscountType(id: gTypeBuyXGetX),
      isExpirable: false,
      isForAllClients: true,
      isRepeatable: rep,
      shopIds: [ShopIds(id: kStoreId)],
      buyXGetX: BuyXGetX(
        productsToBuy: [ProductsToBuy(id: product, name: product)],
        buyProductsAmount: buy,
        getProductsAmount: get,
      ),
    );

// ---- hisob ----
Future<OrderingProvider4> run(
    List<DiscountItem> discounts, List<ReceiptModelSoldItem4> rows) async {
  final box = HiveBoxes.getDiscounts();
  await box.clear();
  await box.addAll(discounts);
  final p = freshProvider();
  p.getCurrentClient.orderedProducts.addAll(rows);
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

double units(ReceiptModelSoldItem4 e) =>
    e.saleType == 2 ? e.value * e.boxValue : e.value.toDouble();

/// Mahsulotning tekin donalari (narx farqidan).
double freeUnits(OrderingProvider4 p, String id) => live(p)
    .where((e) => e.productId == id && e.realPrice > 0)
    .fold(0.0, (s, e) => s + (e.realPrice - e.price) / e.realPrice * units(e));

double money(OrderingProvider4 p) =>
    live(p).fold(0.0, (s, e) => s + (e.realPrice - e.price) * e.value);

double records(OrderingProvider4 p) => live(p).fold(
    0.0, (s, e) => s + e.productDiscount.fold<double>(0, (a, d) => a + d.total));

/// Konsolidatsiyadan keyin serverga ketadigan `discounts` yig'indisi va
/// chek bo'yicha haqiqiy chegirma (oxirida chaqiriladi — qatorlarni o'zgartiradi).
MapEntry<double, double> receipt(OrderingProvider4 p) {
  final r = ReceiptSingleton4.consolidateSoldItems(receiptOf(live(p), const []));
  double wire = 0, real = 0;
  for (final e in r.soldItemList) {
    for (final d in (e.toJson()['discounts'] as List)) {
      wire += (d['value'] as num).toDouble();
    }
    real += (e.realPrice - e.price) * e.value;
  }
  return MapEntry(wire, real); // key: serverga, value: haqiqiy
}

/// Asosiy tekshiruv: X dan [free] dona tekin, pul va yozuvlar mos.
void expectFree(OrderingProvider4 p, num free, {String id = kX}) {
  expect(freeUnits(p, id), closeTo(free, 1e-6), reason: 'tekin dona');
  expect(money(p), closeTo(free * unit[id]!, 1e-3), reason: 'chegirma summasi');
  expect(records(p), closeTo(money(p), 1e-3), reason: 'savat yozuvlari = chegirma');
  for (final e in live(p)) {
    expect(e.price, greaterThanOrEqualTo(-1e-9), reason: 'manfiy narx');
    expect(e.price, lessThanOrEqualTo(e.realPrice + 1e-9));
  }
  final r = receipt(p);
  expect(r.value, closeTo(free * unit[id]!, 1e-3), reason: 'chekdagi chegirma');
  expect(r.key, closeTo(r.value, 1e-3), reason: 'serverga = chekdagi');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setUpPosTestEnv('bxgy_blok_markirovka_test');
    await Pref.setString(PrefKeys.storeId, kStoreId);
  });
  tearDownAll(tearDownPosTestEnv);
  setUp(() => ItemsSingleton.products = [product(kX), product(kA), product(kB)]);
  tearDown(() => HiveBoxes.getDiscounts().clear());

  // ===================================================================
  group('BXGY X→X (A+A): "2 blok olsa 1 blok tekin" = 24 olsa 12', () {
    for (final km in [false, true]) {
      final t = km ? ' [blok KM]' : '';
      test('3 blok, takrorlanmaydi → 1 blok tekin$t', () async {
        final p = await run([bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12)],
            bloklar(kX, 3, km: km));
        expectFree(p, 12);
      });
      test('6 blok, takrorlanmaydi → 1 blok tekin$t', () async {
        final p = await run([bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12)],
            bloklar(kX, 6, km: km));
        expectFree(p, 12);
      });
      test('6 blok, takrorlanadi → 2 blok tekin$t', () async {
        final p = await run(
            [bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12, rep: true)],
            bloklar(kX, 6, km: km));
        expectFree(p, 24);
      });
      test('2 blok → tekin yo\'q$t', () async {
        final p = await run([bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12)],
            bloklar(kX, 2, km: km));
        expectFree(p, 0);
      });
    }
    test('2 blok + 12 dona (aralash) → 12 tekin', () async {
      final p = await run([bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12)],
          [...bloklar(kX, 2), dona(kX, 12)]);
      expectFree(p, 12);
    });
    test('2 blok + 12 markirovkali dona → 12 tekin', () async {
      final p = await run([bxgy('aa', buy: kX, buyAmount: 24, getAmount: 12)],
          [...bloklar(kX, 2, km: true), ...kmDona(kX, 12)]);
      expectFree(p, 12);
    });
  });

  group('BXGY X→X "1+1" (dona hisobida)', () {
    test('1 blok (12), takrorlanadi → 6 tekin', () async {
      final p = await run(
          [bxgy('1+1', buy: kX, buyAmount: 1, getAmount: 1, rep: true)],
          bloklar(kX, 1));
      expectFree(p, 6);
    });
    test('1 blok + 3 dona (15), takrorlanadi → 7 tekin', () async {
      final p = await run(
          [bxgy('1+1', buy: kX, buyAmount: 1, getAmount: 1, rep: true)],
          [...bloklar(kX, 1), dona(kX, 3)]);
      expectFree(p, 7);
    });
    test('1 blok + 3 dona, takrorlanmaydi → 1 tekin', () async {
      final p = await run([bxgy('1+1', buy: kX, buyAmount: 1, getAmount: 1)],
          [...bloklar(kX, 1), dona(kX, 3)]);
      expectFree(p, 1);
    });
    test('5 markirovkali dona, takrorlanadi → 2 tekin', () async {
      final p = await run(
          [bxgy('1+1', buy: kX, buyAmount: 1, getAmount: 1, rep: true)],
          kmDona(kX, 5));
      expectFree(p, 2);
    });
    test('2 blok KM + 3 markirovkali dona (27), takrorlanadi → 13 tekin',
        () async {
      final p = await run(
          [bxgy('1+1', buy: kX, buyAmount: 1, getAmount: 1, rep: true)],
          [...bloklar(kX, 2, km: true), ...kmDona(kX, 3)]);
      expectFree(p, 13);
    });
  });

  // ===================================================================
  group('BXGY A→X (A+B): shart tovari blokda', () {
    test('"1 blok A (6) olsa 1 X tekin": A 2 blok, X 2 dona, takrorlanmaydi → 1',
        () async {
      final p = await run([bxgy('ax', buy: kA, buyAmount: 6, getAmount: 1)],
          [...bloklar(kA, 2), dona(kX, 2)]);
      expectFree(p, 1);
    });
    test('xuddi shu, takrorlanadi → 2', () async {
      final p = await run(
          [bxgy('ax', buy: kA, buyAmount: 6, getAmount: 1, rep: true)],
          [...bloklar(kA, 2), dona(kX, 2)]);
      expectFree(p, 2);
    });
    test('A 1 blok + 5 dona (11 < 12), takrorlanadi → 1', () async {
      final p = await run(
          [bxgy('ax', buy: kA, buyAmount: 6, getAmount: 1, rep: true)],
          [...bloklar(kA, 1), dona(kA, 5), dona(kX, 3)]);
      expectFree(p, 1);
    });
    test('A blok KM 2 ta, X 2 markirovkali dona, takrorlanadi → 2', () async {
      final p = await run(
          [bxgy('ax', buy: kA, buyAmount: 6, getAmount: 1, rep: true)],
          [...bloklar(kA, 2, km: true), ...kmDona(kX, 2)]);
      expectFree(p, 2);
    });
  });

  group('BXGY A→X: tekin X blokda', () {
    test('"A olsa X dan 1 dona tekin": A 1, X 1 blok → blokdan 1 dona tekin',
        () async {
      final p = await run([bxgy('ax', buy: kA, buyAmount: 1, getAmount: 1)],
          [dona(kA, 1), ...bloklar(kX, 1)]);
      expectFree(p, 1);
    });
    test('"A olsa 1 blok X tekin" (get 12): A 1, X 1 blok → blok tekin',
        () async {
      final p = await run([bxgy('ax', buy: kA, buyAmount: 1, getAmount: 12)],
          [dona(kA, 1), ...bloklar(kX, 1)]);
      expectFree(p, 12);
    });
    test('"A olsa 1 blok X tekin": A 1, X 2 blok KM → 1 blok tekin, 1 pulli',
        () async {
      final p = await run([bxgy('ax', buy: kA, buyAmount: 1, getAmount: 12)],
          [dona(kA, 1), ...bloklar(kX, 2, km: true)]);
      expectFree(p, 12);
    });
    test('A 3 dona (takrorlanadi, get 1), X 1 blok + 1 dona → 3 tekin',
        () async {
      final p = await run(
          [bxgy('ax', buy: kA, buyAmount: 1, getAmount: 1, rep: true)],
          [dona(kA, 3), ...bloklar(kX, 1), dona(kX, 1)]);
      expectFree(p, 3);
    });
  });

  group('Bir nechta BXGY → bitta X (A, B → X) + X→X, blok va KM bilan', () {
    List<DiscountItem> setup({bool rep = false}) => [
          bxgy('a', buy: kA, buyAmount: 1, getAmount: 1, rep: rep),
          bxgy('b', buy: kB, buyAmount: 1, getAmount: 1, rep: rep),
          bxgy('xx', buy: kX, buyAmount: 1, getAmount: 1, rep: true),
        ];
    test('A 1, B 1, X 1 blok (12): 2 ulush + 1+1 qolgan 10 dan 5 → 7',
        () async {
      final p = await run(
          setup(), [dona(kA, 1), dona(kB, 1), ...bloklar(kX, 1)]);
      expectFree(p, 7);
    });
    test('A blok (6), B 2 KM, X 5 KM: takrorlanadi → 6+2=8 > 5 → 5 (hammasi)',
        () async {
      final p = await run(setup(rep: true),
          [...bloklar(kA, 1), ...kmDona(kB, 2), ...kmDona(kX, 5)]);
      expectFree(p, 5);
    });
    test('A 1, B 1, X 7 KM: 2 ulush + qolgan 5 dan 2 → 4', () async {
      final p = await run(setup(), [dona(kA, 1), dona(kB, 1), ...kmDona(kX, 7)]);
      expectFree(p, 4);
    });
  });

  // ===================================================================
  group('Buy X Get X: blok', () {
    for (final km in [false, true]) {
      final t = km ? ' [blok KM]' : '';
      test('"24 olsa 12" 3 blok, takrorlanmaydi → 12$t', () async {
        final p = await run([bxgx('bx', buy: 24, get: 12)], bloklar(kX, 3, km: km));
        expectFree(p, 12);
      });
      test('"24 olsa 12" 6 blok, takrorlanadi → 24$t', () async {
        final p = await run(
            [bxgx('bx', buy: 24, get: 12, rep: true)], bloklar(kX, 6, km: km));
        expectFree(p, 24);
      });
      test('"24 olsa 12" 2 blok → 0$t', () async {
        final p = await run([bxgx('bx', buy: 24, get: 12)], bloklar(kX, 2, km: km));
        expectFree(p, 0);
      });
    }
    test('"24 olsa 12" 2 blok + 12 dona → 12', () async {
      final p = await run(
          [bxgx('bx', buy: 24, get: 12)], [...bloklar(kX, 2), dona(kX, 12)]);
      expectFree(p, 12);
    });
    test('"1+1" 1 blok + 3 dona, takrorlanadi → 7', () async {
      final p = await run([bxgx('bx', buy: 1, get: 1, rep: true)],
          [...bloklar(kX, 1), dona(kX, 3)]);
      expectFree(p, 7);
    });
    test('"10+2" 1 blok + 3 dona, takrorlanmaydi → 2', () async {
      final p = await run(
          [bxgx('bx', buy: 10, get: 2)], [...bloklar(kX, 1), dona(kX, 3)]);
      expectFree(p, 2);
    });
    test('"1+1" 2 blok KM + 3 markirovkali dona, takrorlanadi → 13', () async {
      final p = await run([bxgx('bx', buy: 1, get: 1, rep: true)],
          [...bloklar(kX, 2, km: true), ...kmDona(kX, 3)]);
      expectFree(p, 13);
    });
    test('"2+1" 7 markirovkali dona, takrorlanadi → 2', () async {
      final p =
          await run([bxgx('bx', buy: 2, get: 1, rep: true)], kmDona(kX, 7));
      expectFree(p, 2);
    });
  });

  group('Buy X Get X + A→X (aralash), blok bilan', () {
    test('A 1 → X 1 tekin; X 1 blok, "1+1" BuyXGetX takrorlanadi: '
        '1 + qolgan 11 dan 5 → 6', () async {
      final p = await run([
        bxgy('a', buy: kA, buyAmount: 1, getAmount: 1),
        bxgx('bx', buy: 1, get: 1, rep: true),
      ], [
        dona(kA, 1),
        ...bloklar(kX, 1)
      ]);
      expectFree(p, 6);
    });
  });
}
