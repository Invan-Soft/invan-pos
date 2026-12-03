// Diskont effektlari: tekin mahsulot oqimlari (Buy X Get Y, Free Gift,
// Buy X Get X) va ular uchun kerak bo'lgan hisob-kitob holati.
//
// OrderingProvider4 dan ajratildi (2026-08-05) — tanalar o'zgartirilmadi,
// faqat savat ro'yxati va mijoz guruhi parametr sifatida uzatiladi.
//
// FAZA 1-3 DAN FARQI: bu kontroller savatga BOG'LIQ — u savat qatorlarini
// o'zgartiradi (narx, chegirma). Shuning uchun toza "mustaqil modul" emas,
// balki "savatga effekt qo'llovchi". Savat egaligi providerda qoladi.
//
// MUHIM — bu sinf ATAYLAB `ChangeNotifier` EMAS (Faza 2-3 dagi kabi).
//
// Testlar:
//   test/discount_free_products_test.dart   (Buy X Get Y)
//   test/discount_free_gift_test.dart       (Free Gift)
//   test/discount_buy_x_get_x_test.dart     (Buy X Get X)

import 'dart:math' show min;

import 'package:invan2/changes/models/product_discount_model.dart';
import 'package:invan2/changes/singletons/discounts/discount_singleton.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';

class DiscountEffectsController {
  DiscountEffectsController(this._notify);

  final void Function() _notify;

  // Hisob-kitob holati. Public — fasad getter/setter orqali delegatsiya qiladi.
  Map<String, int> showCount = {};
  Map<String, int> showCountFreeGift = {};
  Map<String, ReturnedProduct> returnedProducts = {};
  List<ReturnedGift> returnedFreeGiftProducts = [];
  List<ReturnedGiftX> returnedBuyXGetX = [];
  Map<String, String> giftProducts = {};
  int freeGiftDialogCount = 0;

  /// Savat jami narxi (chegirma qo'llangandan keyingi narx bo'yicha).
  /// O'chirilgan qatorlar (red-delete) hisobga olinmaydi — ular sotilmaydi.
  static num totalPriceForAll(List<ReceiptModelSoldItem4> cart) => cart
      .where((p) => !(p.isDeleted ?? false))
      .fold(0, (sum, p) => sum + p.price * p.value);

  /// Barcha hisob-kitob holatini tozalaydi.
  void resetBookkeeping() {
    returnedProducts = {};
    returnedFreeGiftProducts = [];
    returnedBuyXGetX = [];
    giftProducts = {};
    freeGiftDialogCount = 0;
    showCount = {};
    showCountFreeGift = {};
  }

  void findFreeProducts(List<ReceiptModelSoldItem4> cart, String clientGroupId) {
    // Free Gift threshold har safar qayta hisoblansin
    DiscountSingleton.maxPrice();
    findFreeGiftProducts(cart, clientGroupId);
    findBuyXGetXProducts(cart, clientGroupId);

    // DIQQAT: lokal ro'yxat nomi maydon nomi (`returnedProducts`) bilan
    // to'qnashmasligi kerak — providerda maydon `_returnedProducts` edi,
    // prefiks olinganda ikkisi bir nomga tushib qolardi.
    final found = DiscountSingleton.buyXGetYOrFreeGifts(
          cart,
          clientGroupId,
          0,
          false,
        ) ??
        [];

    // MUHIM: xarita HAR SAFAR noldan qayta quriladi.
    //
    // Avval `found` bo'sh bo'lsa erta `return` qilinardi va eski yozuvlar
    // xaritada qolib ketardi. Natijada "A olsang B tekin" chegirmasida A
    // savatdan o'chirilganda ham `useFreeProducts` eski yozuv bo'yicha B ni
    // tekin qilishda davom etardi (savatda boshqa product bo'lsa —
    // quyidagi threshold ham uni ushlab qololmasdi).
    final rebuilt = <String, ReturnedProduct>{};
    for (final product in found) {
      final discountId = product.discountId;
      if (discountId != null) {
        rebuilt[discountId] = product;
      }
    }
    returnedProducts = rebuilt;
  }

  void findFreeGiftProducts(List<ReceiptModelSoldItem4> cart, String clientGroupId) {
    List<ReturnedGift> returned = DiscountSingleton.buyXGetYOrFreeGifts(
          cart,
          clientGroupId,
          totalPriceForAll(cart),
          true,
        ) ??
        [];
    returnedFreeGiftProducts = returned;
  }

  void findBuyXGetXProducts(List<ReceiptModelSoldItem4> cart, String clientGroupId) {
    final buyXGetXList = DiscountSingleton.getBuyXGetXDiscounts(
      cart,
      clientGroupId,
    );

    if (buyXGetXList.isNotEmpty) {
      returnedBuyXGetX = buyXGetXList;
      returnedBuyXGetX.forEach(
        (element) {},
      );
    } else {
      returnedBuyXGetX = [];
    }
  }

  void useFreeProducts(List<ReceiptModelSoldItem4> cart) {
    // Amal qilmay qolgan Buy X Get Y qatorlarini avval tozalaymiz — bu
    // `returnedProducts` bo'sh bo'lganda ham bajarilishi shart.
    _clearStale(cart, 'Buy X Get Y', returnedProducts.keys.toSet());

    if (returnedProducts.isEmpty) return;

    final orderedProducts = cart;

    final plan = _collectBxgyShares(orderedProducts);

    // Sharti bajarilmagan tekin mahsulot asl narxiga qaytadi — lekin shu
    // mahsulotni BOSHQA chegirma berayotgan bo'lsa, qaytarilmaydi (ilgari
    // shart bajarilmagan chegirma oldingi chegirmaning natijasini o'chirardi).
    for (final id in plan.notMet) {
      if (plan.grouped.containsKey(id)) continue;
      for (final item in orderedProducts) {
        if (item.productId == id) {
          resetItemDiscount(item);
        }
      }
    }

    // 2-bosqich: har tekin mahsulotga uning barcha ulushlari birga qo'llanadi.
    for (final entry in plan.grouped.entries) {
      final productId = entry.key;
      final others = entry.value.where((s) => !s.isSameProduct).toList();
      final selfs = entry.value.where((s) => s.isSameProduct).toList();

      if (others.isEmpty) {
        // Faqat "X olsa X tekin" (Buy X Get Y da o'zi bilan o'zi) — eski xulq
        // aynan saqlanadi: ketma-ket, sharti bajarilmasa qatorlar reset.
        for (final share in selfs) {
          if (share.thresholdMet) {
            _applyFreeShares(orderedProducts, productId, [share]);
          } else {
            for (final item in orderedProducts) {
              if (item.productId == productId) resetItemDiscount(item);
            }
          }
        }
        continue;
      }

      final gifts =
          returnedBuyXGetX.where((g) => g.getProduct?.id == productId).toList();
      if (selfs.isEmpty && gifts.isEmpty) {
        _applyFreeShares(orderedProducts, productId, others);
      } else {
        _applyCombined(orderedProducts, productId, others, selfs, gifts);
      }
    }

    // (ro'yxat havolasi o'zgarmaydi — qayta tayinlash no-op edi)
    _notify();
  }

  /// Buy X Get Y natijalarini ([returnedProducts]) savatga nisbatan tekshirib,
  /// TEKIN MAHSULOT bo'yicha guruhlaydi.
  ///
  /// Bitta tekin mahsulotni bir nechta ALOHIDA chegirma berishi mumkin
  /// ("A olsa X tekin", "B olsa X tekin", "C olsa X tekin"). Ilgari har
  /// chegirma X qatorini noldan qayta hisoblardi va oxirgisi oldingisini bosib
  /// ketardi: A+B+C+3X da faqat 1 ta X tekin bo'lardi, X qatoridagi yozuvlar
  /// esa har biri to'liq summani da'vo qilardi. Endi ulushlar YIG'ILADI.
  ///
  /// - "Boshqa mahsulot → X" ulushi faqat sharti bajarilsa guruhga kiradi;
  ///   bajarilmasa X [_BxgyPlan.notMet] ga.
  /// - "X olsa X tekin" ulushi har doim guruhga kiradi ([_FreeShare.thresholdMet]
  ///   bilan) — aralash hisobda u qolgan X lar bo'yicha qayta hisoblanadi.
  ///
  /// Savatni O'ZGARTIRMAYDI — [useBuyXGetXProducts] ham shu natijaga tayanadi.
  _BxgyPlan _collectBxgyShares(List<ReceiptModelSoldItem4> orderedProducts) {
    final grouped = <String, List<_FreeShare>>{};
    final notMet = <String>{};

    for (final returnedProduct in returnedProducts.values) {
      final mustQty = returnedProduct.mustProductQuantity ?? 0;
      final availableProducts = returnedProduct.availableProducts;
      final returnedProductId = returnedProduct.returnedProductId;
      final returnedProductQty =
          returnedProduct.returnedProductQuantity?.toDouble() ?? 0.0;

      if (availableProducts == null ||
          availableProducts.isEmpty ||
          returnedProductId == null) {
        continue;
      }

      final isSameProduct =
          availableProducts.any((p) => p.id == returnedProductId);

      bool thresholdMet;
      if (isSameProduct) {
        final totalQtyOfProduct = orderedProducts
            .where((p) =>
                p.productId == returnedProductId && !p.isPriceOnlyChanged)
            .fold<num>(
                0,
                (sum, p) =>
                    sum + (p.saleType == 2 ? p.value * p.boxValue : p.value));
        thresholdMet = totalQtyOfProduct >= mustQty + returnedProductQty;
      } else {
        // Har bir "sotib olinishi kerak" product savatda yetarli DONA
        // miqdorida borligini tekshiramiz.
        //
        // Avval bu yerda savatdagi BOSHQA barcha productlarning PUL summasi
        // `mustQty` (dona soni) bilan solishtirilardi. Shu sababli savatga
        // chegirmaga aloqasi yo'q bitta product qo'shilsa ham shart
        // "bajarilgan" bo'lib qolardi va A o'chirilgach B tekinligicha
        // qolib ketardi.
        final buyIds = availableProducts
            .map((p) => p.id)
            .whereType<String>()
            .where((id) => id != returnedProductId)
            .toSet();

        thresholdMet = buyIds.isNotEmpty &&
            buyIds.every((id) => _cartQtyOf(orderedProducts, id) >= mustQty);
      }

      if (!thresholdMet && !isSameProduct) {
        notMet.add(returnedProductId);
        continue;
      }

      grouped.putIfAbsent(returnedProductId, () => []).add(
            _FreeShare.bxgy(
              returnedProduct,
              qty: returnedProductQty,
              isSameProduct: isSameProduct,
              thresholdMet: thresholdMet,
            ),
          );
    }

    return _BxgyPlan(grouped, notMet);
  }

  /// Bitta X ni ham BOSHQA mahsulotlar ("A olsa X tekin"), ham X ning O'ZI
  /// ("X olsa X tekin" — Buy X Get Y da o'zi bilan o'zi yoki Buy X Get X
  /// turi) beradigan holat.
  ///
  /// Qoida (2026-12-03, foydalanuvchi bilan kelishilgan):
  /// 1. Avval boshqa mahsulotlar ulushlari — savatdagi X soni bilan cheklanadi.
  /// 2. "X olsa X tekin" faqat PULGA olingan qolgan X lar bo'yicha: tekin
  ///    berilgan X "sotib olingan" hisoblanmaydi (aks holda bitta X ikki
  ///    marta tekin bo'lardi).
  ///    isRepeatable=true: floor(qolgan / (buy + get)) * get;
  ///    false: qolgan >= buy + get bo'lsa get.
  ///
  /// Misol: A, B, C → X (1+1), X o'zi "1 olsa 1 tekin" (takrorlanadi), savatda
  /// 7 X: A/B/C → 3 tekin, qolgan 4 X → 2 tekin; jami 5 tekin, 2 to'lanadi.
  ///
  /// Buy X Get X turi bunday X ga [useBuyXGetXProducts] da qayta tegmaydi.
  void _applyCombined(
    List<ReceiptModelSoldItem4> orderedProducts,
    String productId,
    List<_FreeShare> others,
    List<_FreeShare> selfs,
    List<ReturnedGiftX> gifts,
  ) {
    num cartQty = orderedProducts
        .where((item) =>
            item.productId == productId &&
            !item.isPriceOnlyChanged &&
            !item.isPriceChanged &&
            !(item.isDeleted ?? false))
        .fold<num>(
            0,
            (sum, item) =>
                sum +
                (item.saleType == 2 ? item.value * item.boxValue : item.value));

    final shares = <_FreeShare>[];

    // 1. Boshqa mahsulotlar ulushlari (savatdagi X bilan cheklangan).
    for (final s in others) {
      final take = min(s.qty, cartQty);
      shares.add(s.withQty(take));
      cartQty -= take;
    }

    // 2. "X olsa X tekin" qoidalari — faqat pulga olingan qolgan X larga.
    final rules = <_FreeShare>[
      ...selfs,
      for (final g in gifts) _FreeShare.buyXGetX(g),
    ];
    for (final r in rules) {
      final buy = r.buy;
      final get = r.getPerSet;
      final setSize = buy + get;
      num free = 0;
      num consumed = 0;
      if (get > 0 && setSize > 0) {
        if (r.isRepeatable) {
          final sets = (cartQty / setSize).floor();
          free = sets * get;
          consumed = sets * setSize;
        } else if (cartQty >= setSize) {
          free = get;
          consumed = setSize;
        }
      }
      shares.add(r.withQty(free));
      cartQty -= consumed;
    }

    _applyFreeShares(orderedProducts, productId, shares);
  }

  /// Bitta tekin mahsulot ([returnedProductId]) qatorlariga uni beradigan
  /// chegirmalar ulushlarini ([shares]) qo'llaydi.
  ///
  /// Jami tekin = ulushlar yig'indisi, savatdagi miqdor bilan cheklanadi
  /// (ortig'i to'lanadi). Har qatordagi tekin miqdor chegirmalar o'rtasida
  /// tartib bo'yicha taqsimlanadi va har chegirma yozuviga FAQAT o'z ulushi
  /// yoziladi — serverga ketadigan chegirmalar yig'indisi qatorning haqiqiy
  /// chegirmasiga teng bo'ladi. Bitta ulush bilan chaqirilsa — ilgarigi
  /// bitta-chegirma xulqi bilan aynan bir xil.
  void _applyFreeShares(
    List<ReceiptModelSoldItem4> orderedProducts,
    String returnedProductId,
    List<_FreeShare> shares,
  ) {
    final prod = ItemsSingleton.getProductById(returnedProductId);
    final firstTierPrice = (prod != null)
        ? ItemsSingleton.onePrice(prod.shopPrices).toDouble()
        : 0.0;

    // Tegishli barcha qatorlar (to'lanadigan + tekin bo'ladigan)
    final eligibleItems = orderedProducts
        .where((item) =>
            item.productId == returnedProductId &&
            !item.isPriceOnlyChanged &&
            !item.isPriceChanged &&
            !(item.isDeleted ?? false))
        .toList();

    // Box itemlar (katta effectiveQty) avval ishlansin — individual itemlar keyinida
    eligibleItems.sort((a, b) {
      final aQty = a.saleType == 2 ? (a.value * a.boxValue) : a.value;
      final bQty = b.saleType == 2 ? (b.value * b.boxValue) : b.value;
      return bQty.compareTo(aQty);
    });

    final shareIds = shares.map((s) => s.discountId).toSet();
    final remaining = [for (final s in shares) s.qty];
    num freeLeft = remaining.fold<num>(0, (sum, q) => sum + q);
    var cursor = 0;

    for (final item in eligibleItems) {
      // 1. Pog'ona narxi 1-talikdan ARZON bo'lsa (ulgurji chegirma) —
      // tekin mahsulot bilan ikki marta chegirma bo'lmasin, 1-talik narx
      // qo'yiladi. Pog'ona QIMMAT bo'lsa (ko'p olsa narx oshadi) tegilmaydi —
      // aks holda kassa pog'ona narxini yo'qotib, 1-talikda sotardi.
      // useBuyXGetXProducts bilan bir xil qoida.
      if (firstTierPrice > 0) {
        final adjustedFirstTierPrice = item.saleType == 2
            ? firstTierPrice * item.boxValue
            : firstTierPrice;
        if (adjustedFirstTierPrice > item.realPrice) {
          item.realPrice = adjustedFirstTierPrice;
          item.onlyPrice = adjustedFirstTierPrice;
        }
      }

      if (freeLeft <= 0) {
        // To'lanadigan qator — chegirmasiz qoladi
        item.price = item.realPrice;
        item.discountPercent = 0;
        item.singleDiscount = 0;
        resetItemDiscount(item); // eski chegirmalarni tozalaydi
        continue;
      }

      final itemQty = item.saleType == 2
          ? (item.value * item.boxValue).toDouble()
          : item.value.toDouble();
      final effectiveFree = freeLeft >= itemQty ? itemQty : freeLeft;
      freeLeft -= effectiveFree;

      final paidQty = itemQty - effectiveFree;
      final ratio = paidQty / itemQty;

      item
        ..price = item.realPrice * ratio
        ..discountPercent = 100 - (ratio * 100)
        ..singleDiscount = (item.realPrice * effectiveFree) / itemQty;

      item.discount.clear();
      // Qator narxi shu yerda NOLDAN hisoblanadi — undagi har qanday eski
      // Buy X Get Y / Buy X Get X yozuvi endi eskirgan (amaldagilari [shares]
      // ichida). Ilgari faqat shu chegirmaning yozuvi olinardi va qolgan
      // eskirgan Buy X Get X yozuvi keyin `useBuyXGetXProducts._clearStale`
      // da butun qatorni (bu tekinni ham) o'chirib yuborardi.
      item.productDiscount.removeWhere((e) =>
          shareIds.contains(e.idd) ||
          e.typeName == 'Buy X Get Y' ||
          e.typeName == 'Buy X Get X');

      // Qatordagi tekin miqdorni chegirmalar o'rtasida taqsimlash.
      num toAssign = effectiveFree;
      while (toAssign > 0 && cursor < shares.length) {
        final take = min(remaining[cursor], toAssign);
        if (take > 0) {
          final share = shares[cursor];
          item.productDiscount.add(ProductDiscountModel(
            idd: share.discountId,
            typeId: share.discountGroupType,
            typeName: share.typeName,
            name: share.discountName,
            value: item.discountPercent ?? 100,
            // = singleDiscount * value, faqat shu chegirmaning ulushi uchun
            total: item.realPrice * take / itemQty * item.value,
          ));
          remaining[cursor] -= take;
          toAssign -= take;
        }
        if (remaining[cursor] <= 0) cursor++;
      }

      DiscountSingleton.addDiscountForProduct(item);
    }
  }

  void useFreeGiftProducts(List<ReceiptModelSoldItem4> cart) {
    final orderedProducts = cart;

    // Endi amal qilmaydigan sovg'alarni bekor qilamiz.
    //
    // Ilgari bu faqat `returnedFreeGiftProducts` TO'LIQ bo'sh bo'lgandagina
    // bajarilardi. Bir nechta Free Gift bosqichi bo'lganda (50k → B, 100k → G)
    // savat 100k dan pastga tushsa ro'yxat bo'sh bo'lmasdi — pastki bosqich
    // qolardi — va yuqori bosqichning sovg'asi (G) tekinligicha qolib ketardi.
    final activeGiftIds = returnedFreeGiftProducts
        .map((g) => g.getProduct?.id)
        .whereType<String>()
        .toSet();

    for (final giftId in giftProducts.keys.toList()) {
      if (activeGiftIds.contains(giftId)) continue;
      for (final item in orderedProducts) {
        if (item.isPriceOnlyChanged) continue;
        if (item.productId == giftId && item.price != item.realPrice) {
          resetItemDiscount(item);
        }
      }
      giftProducts.remove(giftId);
    }

    if (returnedFreeGiftProducts.isEmpty) return;

    for (final gift in returnedFreeGiftProducts) {
      final giftProductId = gift.getProduct?.id;
      if (giftProductId == null) continue;

      final nonGiftTotal = orderedProducts
          .where((p) =>
              p.productId != giftProductId &&
              !p.isPriceOnlyChanged &&
              !(p.isDeleted ?? false))
          .fold<num>(0, (sum, p) => sum + p.realPrice * p.value);

      final giftItems = orderedProducts
          .where((item) =>
              item.productId == giftProductId &&
              !item.isPriceOnlyChanged &&
              !item.isPriceChanged &&
              !(item.isDeleted ?? false))
          .toList();

      // Sovg'a producti savatda bo'lsa, uning to'lanadigan qismi ham
      // threshold ga kiritiladi: (savatdagi sovg'a product summasi − tekin qism)
      // + boshqa productlar summasi >= buyAmount.
      final giftProductInCartValue =
          giftItems.fold<num>(0, (sum, p) => sum + p.realPrice * p.value);
      final giftRealPrice =
          giftItems.isNotEmpty ? giftItems.first.realPrice : 0;
      final freeValue = giftRealPrice * gift.getProductAmount;
      final effectivePaidTotal =
          nonGiftTotal + giftProductInCartValue - freeValue;

      if (effectivePaidTotal >= gift.buyAmount) {
        // Threshold qondirildi — faqat gift.getProductAmount miqdorini tekin ber
        giftProducts[giftProductId] = gift.discountId ?? '';
        num freeLeft = gift.getProductAmount.toDouble();

        for (final item in giftItems) {
          if (freeLeft <= 0) {
            // Kvota tugadi — bu qatorni to'liq narxda qoldirish kerak
            resetItemDiscount(item);
            continue;
          }

          final itemQty = item.saleType == 2
              ? (item.value * item.boxValue).toDouble()
              : item.value.toDouble();
          final effectiveFree = freeLeft >= itemQty ? itemQty : freeLeft;
          freeLeft -= effectiveFree;

          final ratio = (itemQty - effectiveFree) / itemQty;
          item
            ..price = item.realPrice * ratio
            ..discountPercent = 100 - (ratio * 100)
            ..singleDiscount = (item.realPrice * effectiveFree) / itemQty;

          item.discount.clear();
          DiscountSingleton.addDiscountForProduct(item);
          addDiscountForReceipt(item, gift.discountName ?? '',
              gift.discountId ?? '', gift.discountGroupType ?? '');
        }
      } else {
        for (final item in giftItems) {
          if (item.price != item.realPrice) {
            resetItemDiscount(item);
          }
        }
        giftProducts.remove(giftProductId);
      }
    }

    // (ro'yxat havolasi o'zgarmaydi — qayta tayinlash no-op edi)
  }

  void useBuyXGetXProducts(List<ReceiptModelSoldItem4> cart) {
    // Amal qilmay qolgan Buy X Get X qatorlarini avval tozalaymiz — bu
    // `returnedBuyXGetX` bo'sh bo'lganda ham bajarilishi shart (masalan
    // diskont bazadan o'chirilgan yoki muddati tugagan).
    _clearStale(cart, 'Buy X Get X', _activeBuyXGetXIds());

    if (returnedBuyXGetX.isEmpty) return;

    final orderedProducts = cart;

    // X ni boshqa mahsulot ham bersa ("A olsa X tekin") — X `useFreeProducts`
    // da aralash hisoblangan (`_applyCombined`): bu Buy X Get X ulushi ham
    // o'sha yerda. Bu yerda qayta qo'llansa A/B/C bergan tekinlar o'chardi.
    final combined = _collectBxgyShares(orderedProducts)
        .grouped
        .entries
        .where((e) => e.value.any((s) => !s.isSameProduct))
        .map((e) => e.key)
        .toSet();

    for (ReturnedGiftX gift in returnedBuyXGetX) {
      final productId = gift.getProduct?.id;
      if (productId == null) continue;
      if (combined.contains(productId)) continue;

      // Shu productId ga tegishli barcha normal qatorlar
      final items = orderedProducts
          .where((item) =>
              item.productId == productId &&
              !item.isPriceOnlyChanged &&
              !item.isPriceChanged &&
              !(item.isDeleted ?? false))
          .toList();

      if (items.isEmpty) continue;

      // Tekin soni SHU YERDA savatdagi JAMI dona bo'yicha hisoblanadi.
      //
      // `returnedBuyXGetX` dialog rejimida yig'iladi (getBuyXGetXDiscountsOnly
      // → `forDialogOnly: true`): undagi `getProductAmount` — aksiya SOZLAMASI,
      // yozuv esa `totalQty + 1 >= buy` bo'lganda paydo bo'ladi (to'plam hali
      // to'lmagan bo'lishi mumkin). Ilgari ko'p qatorli yo'l (markirovka — har
      // skan alohida qator) shu sozlamani to'g'ridan TEKIN SONI deb olardi:
      // "2 olsa 1 tekin", 2 qator → 1 tekin (0 bo'lishi kerak); takrorlanadigan
      // aksiyada qator qancha bo'lmasin 1 tekin.
      final buy = gift.buyAmount.toDouble();
      final get = (gift.getPerSet ?? gift.getProductAmount).toDouble();
      final setSize = buy + get;
      final totalQty =
          items.fold<double>(0, (sum, item) => sum + _effectiveQty(item));

      num freeQty = 0;
      if (get > 0 && setSize > 0 && totalQty >= setSize) {
        freeQty = gift.isRepeatable ? (totalQty / setSize).floor() * get : get;
      }

      if (freeQty <= 0) {
        // To'plam to'lmagan — tekin yo'q. Faqat shu aksiya yozuvi bor
        // qatorlar asl holatiga qaytadi. (Ilgari bitta qatorli yo'l bu holda
        // ham realPrice ni 1-talik narxga ko'tarardi — tushuvchi pog'ona narxi
        // yo'qolib, mijoz qimmatroq to'lardi; 0 so'mlik yozuv qoldirardi.)
        for (final item in items) {
          if (item.productDiscount.any((d) => d.idd == gift.discountId)) {
            resetItemDiscount(item);
          }
        }
        continue;
      }

      // ================== 1. BITTA QATOR (oddiy mahsulot) ==================
      if (items.length == 1) {
        final item = items.first;

        // Discount bo'lsa - 3 talik narx emas, 1-chi (asosiy) narxdan hisoblansin
        final prod = ItemsSingleton.getProductById(gift.getProduct?.id ?? '');
        final firstTierPrice = prod != null
            ? ItemsSingleton.onePrice(prod.shopPrices).toDouble()
            : 0.0;
        if (firstTierPrice > 0 && firstTierPrice > item.realPrice) {
          item.realPrice = firstTierPrice;
          item.onlyPrice = firstTierPrice;
          item.price = firstTierPrice;
        }

        final paidQty = totalQty - freeQty;

        if (paidQty > 0) {
          final ratio = paidQty / totalQty;
          item.price = item.realPrice * ratio;
          item.discountPercent = 100 - (ratio * 100);
          item.singleDiscount = (item.realPrice * freeQty) / totalQty;
        } else {
          item.price = 0;
          item.discountPercent = 100;
          item.singleDiscount = item.realPrice;
        }

        // Discount model
        item.discount.clear();
        final discountModel = ProductDiscountModel(
          idd: gift.discountId ?? '',
          typeId: gift.discountGroupType ?? '',
          typeName: 'Buy X Get X',
          name: gift.discountName ?? '',
          value: item.discountPercent ?? 100,
          total: item.singleDiscount * item.value,
        );

        item.productDiscount.removeWhere((e) => e.idd == discountModel.idd);
        item.productDiscount.add(discountModel);
        DiscountSingleton.addDiscountForProduct(item);
      } else {
        // ================== 2. BIR NECHTA QATOR ==================
        // Oxirgi qo'shilgan qatorlar avval tekin bo'ladi.
        //
        // Blok qatori tabiiy nisbatgacha cheklanadi (ortiqcha tekin dona
        // qatorlariga o'tadi): floor(itemQty / (buy + get)) * get. Ilgari
        // `buy` ikki marta olinardi ("simmetrik" faraz, get == buy) — get != buy
        // da blok cheklovi noto'g'ri edi.
        final ordered = items.reversed.toList();
        final qtys = [for (final item in ordered) _effectiveQty(item)];
        final alloc = List<double>.filled(ordered.length, 0);
        num freeQtyLeft = freeQty;

        for (var i = 0; i < ordered.length && freeQtyLeft > 0; i++) {
          final naturalCap = ordered[i].saleType == 2
              ? (qtys[i] / setSize).floor() * get
              : qtys[i];
          final take = min<num>(naturalCap, freeQtyLeft).toDouble();
          alloc[i] = take;
          freeQtyLeft -= take;
        }
        // Tabiiy cheklovlar yetmasa (faqat bloklar, masalan "7+1" va 2 blok)
        // qolgan tekin bo'sh joyi bor qatorlarga beriladi — tekin yo'qolmaydi.
        for (var i = 0; i < ordered.length && freeQtyLeft > 0; i++) {
          final take = min<num>(qtys[i] - alloc[i], freeQtyLeft).toDouble();
          alloc[i] += take;
          freeQtyLeft -= take;
        }

        for (var i = 0; i < ordered.length; i++) {
          final item = ordered[i];
          final itemQty = qtys[i];
          final freeInThis = alloc[i];

          if (freeInThis <= 0) {
            resetItemDiscount(item);
            continue;
          }

          if (freeInThis >= itemQty) {
            // Butun qator tekin
            item.price = 0;
            item.discountPercent = 100;
            item.singleDiscount = item.realPrice;
          } else {
            // Qisman tekin
            final paidQty = itemQty - freeInThis;
            final ratio = paidQty / itemQty;
            item.price = item.realPrice * ratio;
            item.discountPercent = 100 - (ratio * 100);
            item.singleDiscount = (item.realPrice * freeInThis) / itemQty;
          }

          // Discount model
          item.discount.clear();
          final discountModel = ProductDiscountModel(
            idd: gift.discountId ?? '',
            typeId: gift.discountGroupType ?? '',
            typeName: 'Buy X Get X',
            name: gift.discountName ?? '',
            value: item.discountPercent ?? 100,
            total: item.singleDiscount * item.value,
          );

          item.productDiscount.removeWhere((e) => e.idd == discountModel.idd);
          item.productDiscount.add(discountModel);
          DiscountSingleton.addDiscountForProduct(item);
        }
      }
    }

    _notify();
  }

  /// [productId] uchun savatdagi umumiy dona soni (blok qatorlari donaga
  /// yoyiladi). Qo'lda narxi tuzatilgan va o'chirilgan qatorlar hisobga
  /// olinmaydi.
  /// Qatorning dona soni (blok — `value × boxValue`).
  static double _effectiveQty(ReceiptModelSoldItem4 item) => item.saleType == 2
      ? (item.value * item.boxValue).toDouble()
      : item.value.toDouble();

  static num _cartQtyOf(List<ReceiptModelSoldItem4> cart, String productId) =>
      cart
          .where((p) =>
              p.productId == productId &&
              !p.isPriceOnlyChanged &&
              !(p.isDeleted ?? false))
          .fold<num>(
              0,
              (sum, p) =>
                  sum + (p.saleType == 2 ? p.value * p.boxValue : p.value));

  /// Hozir amal qilayotgan Buy X Get X chegirmalarining IDlari.
  Set<String> _activeBuyXGetXIds() => returnedBuyXGetX
      .map((g) => g.discountId)
      .whereType<String>()
      .toSet();

  /// Endi amal qilmaydigan chegirmalarni savat qatorlaridan olib tashlaydi.
  ///
  /// [typeName] — `productDiscount` dagi belgi ('Buy X Get Y' / 'Buy X Get X').
  /// Qatorda shu turdagi yozuv bor, lekin uning IDsi [activeIds] da yo'q
  /// bo'lsa (masalan "sotib olinishi kerak" product savatdan o'chirilgan yoki
  /// diskontning o'zi bazadan yo'qolgan), qator asl narxiga qaytariladi.
  void _clearStale(
    List<ReceiptModelSoldItem4> cart,
    String typeName,
    Set<String> activeIds,
  ) {
    for (final item in cart) {
      if (item.isPriceOnlyChanged) continue;
      final hasStale = item.productDiscount
          .any((d) => d.typeName == typeName && !activeIds.contains(d.idd));
      if (hasStale) resetItemDiscount(item);
    }
  }

  void resetItemDiscount(ReceiptModelSoldItem4 item) {
    item
      ..price = item.realPrice
      ..discountPercent = 0
      ..singleDiscount = 0
      ..discount.clear()
      ..productDiscount.clear();
  }

  ReceiptModelSoldItem4 addDiscountForReceipt(ReceiptModelSoldItem4 item,
      String discountName, String discountId, String discountGroupType) {
    ProductDiscountModel productDiscountModel = ProductDiscountModel(
      idd: discountId,
      typeId: discountGroupType,
      typeName: discountName,
      name: discountName,
      value: item.singleDiscount,
      total: 0,
    );
    item.productDiscount.removeWhere((e) => e.idd == productDiscountModel.idd);
    item.productDiscount.add(productDiscountModel);
    return item;
  }
}

/// Bitta chegirmaning bitta tekin mahsulotdagi ulushi (useFreeProducts uchun).
class _FreeShare {
  _FreeShare._({
    required this.discountId,
    required this.discountGroupType,
    required this.discountName,
    required this.typeName,
    required this.qty,
    required this.isSameProduct,
    required this.thresholdMet,
    required this.buy,
    required this.getPerSet,
    required this.isRepeatable,
  });

  factory _FreeShare.bxgy(
    ReturnedProduct p, {
    required num qty,
    required bool isSameProduct,
    required bool thresholdMet,
  }) =>
      _FreeShare._(
        discountId: p.discountId ?? '',
        discountGroupType: p.discountGroupType ?? '',
        discountName: p.discountName ?? '',
        typeName: 'Buy X Get Y',
        qty: qty,
        isSameProduct: isSameProduct,
        thresholdMet: thresholdMet,
        buy: p.mustProductQuantity ?? 0,
        getPerSet: p.getPerSet ?? 0,
        isRepeatable: p.isRepeatable,
      );

  /// Buy X Get X turi — doim "X olsa X tekin" (aralash hisob uchun).
  factory _FreeShare.buyXGetX(ReturnedGiftX g) => _FreeShare._(
        discountId: g.discountId ?? '',
        discountGroupType: g.discountGroupType ?? '',
        discountName: g.discountName ?? '',
        typeName: 'Buy X Get X',
        qty: g.getProductAmount,
        isSameProduct: true,
        thresholdMet: true,
        buy: g.buyAmount,
        getPerSet: g.getPerSet ?? 0,
        isRepeatable: g.isRepeatable,
      );

  _FreeShare withQty(num q) => _FreeShare._(
        discountId: discountId,
        discountGroupType: discountGroupType,
        discountName: discountName,
        typeName: typeName,
        qty: q,
        isSameProduct: isSameProduct,
        thresholdMet: thresholdMet,
        buy: buy,
        getPerSet: getPerSet,
        isRepeatable: isRepeatable,
      );

  final String discountId;
  final String discountGroupType;
  final String discountName;

  /// `productDiscount` dagi belgi: 'Buy X Get Y' yoki 'Buy X Get X'.
  final String typeName;

  /// Shu chegirma beradigan tekin miqdor (isRepeatable hisobga olingan).
  final num qty;

  /// "X olsa X tekin" — sotib olinadigan va tekin mahsulot bir xil.
  final bool isSameProduct;

  /// Savat bo'yicha sharti bajarilganmi (faqat "X olsa X tekin" uchun false
  /// bo'lishi mumkin — boshqalari bajarilmasa guruhga kirmaydi).
  final bool thresholdMet;

  /// Aksiya sozlamasi: nechta olsa ([buy]) nechta tekin ([getPerSet]).
  final num buy;
  final num getPerSet;
  final bool isRepeatable;
}

/// [DiscountEffectsController._collectBxgyShares] natijasi.
class _BxgyPlan {
  _BxgyPlan(this.grouped, this.notMet);

  /// Tekin mahsulot ID → uni beradigan ulushlar (aksiyalar tartibida).
  final Map<String, List<_FreeShare>> grouped;

  /// Sharti bajarilmagan "boshqa mahsulot → X" aksiyalarining X lari.
  final Set<String> notMet;
}
