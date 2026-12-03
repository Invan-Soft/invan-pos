
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:invan2/changes/domain/marking/fiscal_mxik_fallback.dart';
import 'package:invan2/changes/domain/receipt/receipt_vat.dart';
import 'package:invan2/changes/domain/receipt/receipt_epay.dart';
import 'package:invan2/changes/models/discount_model.dart';
import 'package:invan2/changes/models/ofd/epos_response_model.dart';
import 'package:invan2/changes/models/product/sale_item_model.dart';
import 'package:invan2/changes/models/product_discount_model.dart';
import 'package:invan2/changes/services/log_helper.dart';
import 'package:invan2/changes/services/receipt_api_4.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/my_objectbox/my_objectbox.dart';
import 'package:invan2/utils/utils.dart';
import 'package:objectbox/objectbox.dart';
import '../../../../../../../changes/services/app_constants.dart';
import 'package:uuid/uuid.dart';

import '../../../../../../../utils/util_functions.dart';

class ReceiptSingleton4 {
  static Future<void> toOBJECTBOX(
    ReceiptModel4 receiptModel4, {
    CommunicatorRESPONSE? communicatorRECEIPT,
    num? clientBalance,
  }) async {
    // Konsolidatsiya faqat SOTUV chekiga: savat qatorlari (blok qatori value=1
    // token) shu yerda dona hisobiga birlashadi. Vozvrat cheki qatorlari esa
    // return sahifasidan allaqachon dona hisobida keladi — qayta konsolidatsiya
    // blok qatorining dona value'sini blok soni deb olib value'ni boxValue
    // marta oshirib yuborardi (12 dona -> "12 blok"=144 dona buzilishi).
    if (!receiptModel4.isRefund) {
      receiptModel4 = consolidateSoldItems(receiptModel4);
    }

    // Refund uchun externalId return_bloc da oldindan set qilingan (API bilan bir xil bo'lsin)
    // Sotuv uchun: ID larni box.put DAN OLDIN beramiz — crash bo'lsa to'liq saqlanadi yoki umuman saqlanmaydi
    if (!receiptModel4.isRefund) {
      receiptModel4.externalId = await getCheckNo();
      receiptModel4.orderId = const Uuid().v7();
    }

    // Discount ToMany'larni qayta print ucun ishonchli saqlash — nested cascade
    // ba'zida ToMany linklarni to'liq saqlamaydi, shu sababli explicit put
    final pdBox = MyObjectbox.saleStore.box<ProductDiscountModel>();
    final dBox = MyObjectbox.saleStore.box<DiscountModel>();
    for (final soldItem in receiptModel4.soldItemList) {
      for (final pd in soldItem.productDiscount) {
        if (pd.id == 0) pdBox.put(pd);
      }
      for (final d in soldItem.discount) {
        if (d.id == 0) dBox.put(d);
      }
    }

    final box = MyObjectbox.saleStore.box<ReceiptModel4>();
    int i = box.put(receiptModel4);
    receiptModel4.id = i;

    final refundInfo = receiptModel4.refundInfo;
    if (refundInfo != null && refundInfo.isNotEmpty) {
      try {
        final decoded = jsonDecode(refundInfo);
        if (decoded is Map<String, dynamic>) {
          Info info = Info.fromJson(decoded);
          receiptModel4.terminalId = info.terminalId;
          receiptModel4.receiptSeq = int.tryParse(info.receiptSeq ?? "0") ?? 0;
          receiptModel4.dateTimeOFD = info.dateTime ?? "";
          receiptModel4.fiscalSign = info.fiscalSign;
        } else {
          if (kDebugMode) {
            print("❌ refundInfo noto‘g‘ri formatda (Map emas)");
          }
        }
      } catch (e) {
        if (kDebugMode) {
          print("❌ refundInfo JSON parse qilishda xatolik: $e");
        }
      }
    }

    box.put(receiptModel4, mode: PutMode.update);
    // DIQQAT: smena yig'indilari endi HAR sotuvda shifts.hive ga yozilmaydi.
    // Sabab: getCurrentHiveShift() Z/X-otchotda barcha summalarni ObjectBox
    // cheklaridan qaytadan hisoblaydi — shu sababli per-sotuv yozuv ortiqcha edi.
    // Eski kod shifts.hive ni har sotuvda yangilab, Hive compaction'ini tez-tez
    // ishga tushirardi; svet o'chgan/ilova o'ldirilgan lahzaga to'g'ri kelsa,
    // fayl 0KB bo'lib buzilardi (smena yozuvi yo'qoladi, otchot bo'sh chiqadi).
    // Eski chaqiruvlar (endi kerak emas):
    //   ShiftSingleton4.updateShiftOnRefund(receiptModel4.payment);
    //   ShiftSingleton4.updateTheShift(receiptModel4.payment,
    //       receiptModel4.zdachiToCashback ?? 0, countDiscounts(receiptModel4));

    bool doubleReceipt = Pref.getBool(PrefKeys.doubleReceipt, false);
    if (doubleReceipt) {
      int n = Pref.getInt(PrefKeys.restaurantReceiptNo, 1);
      await Pref.setInt(PrefKeys.restaurantReceiptNo, n == 999 ? 1 : n + 1);
      await PrintingMethods.printCheck(
        receiptModel4,
        receiptModel4.sdacha,
        incomInfo: communicatorRECEIPT?.info,
        method: communicatorRECEIPT?.method,
        itemInfo: communicatorRECEIPT?.itemInfo,
        clientBalance: clientBalance,
      );
    } else {
      await PrintingMethods.printCheck(
        receiptModel4,
        receiptModel4.sdacha,
        incomInfo: communicatorRECEIPT?.info,
        method: communicatorRECEIPT?.method,
        itemInfo: communicatorRECEIPT?.itemInfo,
        clientBalance: clientBalance,
      );
    }
  }

  static ReceiptModel4 consolidateSoldItems(ReceiptModel4 receiptModel4) {
    Map<String, ReceiptModelSoldItem4> uniqueItems = {};
    Map<String, double> totalSingleDiscount = {};
    Map<String, double> totalPrice = {};
    Map<String, double> totalOnlyPrice = {};
    Map<String, double> totalRealPrice = {};
    Map<String, List<String>> allMarks = {};
    Map<String, List<String>> allBoxMarks = {};
    Map<String, int> totalBoxQuantity = {};
    Map<String, int> boxValueMap = {};
    // Har qatorning aksiya yozuvlari. Ilgari faqat birinchi qatorniki qolardi:
    // markirovkada (har KM alohida qator) serverga aksiyalar bo'yicha chegirma
    // kam ketardi (EC6: 12 000 o'rniga 3 000).
    Map<String, List<ProductDiscountModel>> allDiscounts = {};
    Map<String, int> lineCount = {};

    for (ReceiptModelSoldItem4 r in receiptModel4.soldItemList) {
      // Bir xil productId dagi barcha itemlar (box, individual, utsenka) birlashtiriladi
      final key = r.productId;
      allDiscounts.putIfAbsent(key, () => []).addAll(r.productDiscount);
      lineCount[key] = (lineCount[key] ?? 0) + 1;

      // Actual amount paid per item (not normalized): box price already represents N units
      if (uniqueItems.containsKey(key)) {
        uniqueItems[key]!.value += r.value;
        totalSingleDiscount[key] =
            (totalSingleDiscount[key] ?? 0) + r.singleDiscount * r.value;
        totalPrice[key] = (totalPrice[key] ?? 0) + r.price * r.value;
        totalOnlyPrice[key] =
            (totalOnlyPrice[key] ?? 0) + r.onlyPrice * r.value;
        totalRealPrice[key] =
            (totalRealPrice[key] ?? 0) + r.realPrice * r.value;
        if (r.saleType == 2) {
          totalBoxQuantity[key] =
              (totalBoxQuantity[key] ?? 0) + r.value.toInt();
          if (r.boxValue > 0) boxValueMap[key] = r.boxValue;
          uniqueItems[key]!.saleType = 2;
        }
      } else {
        uniqueItems[key] = r;
        totalSingleDiscount[key] = r.singleDiscount * r.value;
        totalPrice[key] = r.price * r.value;
        totalOnlyPrice[key] = r.onlyPrice * r.value;
        totalRealPrice[key] = r.realPrice * r.value;
        allMarks[key] = [];
        allBoxMarks[key] = [];
        if (r.saleType == 2) {
          totalBoxQuantity[key] = r.value.toInt();
          if (r.boxValue > 0) boxValueMap[key] = r.boxValue;
        } else {
          totalBoxQuantity[key] = 0;
        }
      }
      if (r.mark != null && r.mark!.isNotEmpty) {
        if (r.saleType == 2) {
          allBoxMarks[key]!.add(r.mark!);
        } else {
          allMarks[key]!.add(r.mark!);
        }
      }
    }

    for (final key in uniqueItems.keys) {
      final item = uniqueItems[key]!;
      final totalDiscount = totalSingleDiscount[key] ?? 0;
      final priceTotal = totalPrice[key] ?? 0;
      final onlyPriceTotal = totalOnlyPrice[key] ?? 0;
      final realPriceTotal = totalRealPrice[key] ?? 0;

      item.boxQuantity = totalBoxQuantity[key] ?? 0;
      item.boxValue = boxValueMap[key] ?? 0;
      if (item.boxQuantity > 0) {
        item.saleType = 2;
        item.productName = item.productName.replaceAll(' //blok', '');
      }
      // Expand value to physical unit count FIRST so price division is correct.
      // Example: 1 box(8) + 4 individual → value = 1*8 + (5-1) = 12 physical units
      if (item.boxQuantity > 0 && item.boxValue > 0) {
        item.value = item.boxQuantity * item.boxValue + (item.value - item.boxQuantity);
      }

      // Divide total money by physical unit count → correct per-unit price
      if (item.value > 0) {
        item.price = priceTotal / item.value;
        item.onlyPrice = onlyPriceTotal / item.value;
        item.realPrice = realPriceTotal / item.value;
        item.singleDiscount = item.realPrice > item.price
            ? double.parse((item.realPrice - item.price).toStringAsFixed(2))
            : double.parse((totalDiscount / item.value).toStringAsFixed(2));
      }

      item.mark = (allMarks[key] ?? []).join('\n');
      item.boxMark = (allBoxMarks[key] ?? []).join('\n');

      // Bitta qatorli mahsulot — yozuvlar o'zgarishsiz qoladi.
      if ((lineCount[key] ?? 0) > 1) {
        final merged = mergeDiscountRecords(allDiscounts[key] ?? const []);
        item.productDiscount
          ..clear()
          ..addAll(merged);
      }
    }

    receiptModel4.soldItemList.clear();
    receiptModel4.soldItemList.addAll(uniqueItems.values.toList());
    return receiptModel4;
  }

  /// Bir mahsulot qatorlaridagi aksiya yozuvlari: bir aksiyaniki (idd, bo'sh
  /// bo'lsa nomi) bitta yozuvga, summasi (`total`) qo'shiladi. Tartib birinchi
  /// uchrashi bo'yicha. Yagona yozuv asl obyekt bo'lib qoladi.
  @visibleForTesting
  static List<ProductDiscountModel> mergeDiscountRecords(
      List<ProductDiscountModel> records) {
    final groups = <String, List<ProductDiscountModel>>{};
    for (final d in records) {
      groups.putIfAbsent(d.idd.isNotEmpty ? d.idd : d.name, () => []).add(d);
    }
    return [
      for (final g in groups.values)
        if (g.length == 1)
          g.first
        else
          ProductDiscountModel(
            idd: g.first.idd,
            typeId: g.first.typeId,
            typeName: g.first.typeName,
            name: g.first.name,
            value: g.first.value,
            total: g.fold<double>(0, (s, d) => s + d.total),
          ),
    ];
  }

  static Future<String> getCheckNo() async {
    int i = Pref.getInt(PrefKeys.checkNo, 1);
    await Pref.setInt(PrefKeys.checkNo, i + 1);
    String charcter = Pref.getString(PrefKeys.checkId, "");
    return "$charcter$i";
  }

 
  /// Chek qatori mahsulotining adminka `is_marking` bayrog'i (katalogdan).
  ///
  /// Bayroq chek qatorida saqlanmaydi, shuning uchun `ItemsSingleton` dan
  /// o'qiladi. Faqat fallback UMUMAN mumkin bo'lganda (MXIK markirovka
  /// ro'yxatida va KM yo'q) qidiriladi — katalog bo'ylab chiziqli qidiruv
  /// har qator uchun bekorga yurmasin.
  ///
  /// Mahsulot katalogda yo'q (o'chirilgan, eski chek vozvrati) yoki qidiruv
  /// xato bersa — `false`: qaror MXIK va KM bo'yicha qilinadi. Bu yo'l to'lov
  /// yo'li, shuning uchun hech qachon exception tashlamasligi kerak.
  static bool _isMarkingInCatalog(ReceiptModelSoldItem4 e) {
    if (!FiscalMxikFallback.mayNeedFallback(mxik: e.mxik, mark: e.mark)) {
      return false; // natija baribir ishlatilmaydi — qidiruv shart emas
    }
    try {
      return ItemsSingleton.getProductById(e.productId)?.isMarking ?? false;
    } catch (_) {
      return false;
    }
  }

    static Map<String, dynamic> saleOnOFD(ReceiptModel4 incomingReceipt) {
    ReceiptModel4 receipt = ReceiptApi4.func(incomingReceipt);

    final paynetId = Pref.getString(PrefKeys.paynetId, "");

    // To'lov tasnifi (naqd / karta / cashback / QR-Uzum) qog'oz chek
    // QQS'i bilan BIR XIL qoidadan: lib/changes/domain/receipt/receipt_vat.dart
    // (vozvratda hammasi naqd; sotuvda nom/ID bo'yicha; noma'lum → karta;
    // Click Pass / Payme Go → karta, Click/Payme QR va Uzum → Other).
    final FiscalPaymentSplit split = FiscalPaymentSplit.of(receipt);
    // Vozvratda provayderga hech narsa qaytarilmaydi va ExtraInfo bo'sh.
    final ReceiptEpay epay = receipt.isRefund
        ? ReceiptEpay.empty
        : ReceiptEpay.decode(receipt.epayJson);
    // Tiyinda, butun songa yaxlitlab — float changi FiscalReceiptModel'dagi
    // `.toInt()` kesishida 1 tiyin yo'qotmasin.
    final double receivedCashValue = (split.cash * 100).roundToDouble();
    final double receivedCardValue = (split.card * 100).roundToDouble();
    final double otherValue = split.epay;
    final double cashbackValue = split.cashback;

    receipt.cashback = cashbackValue.round();

    final bool receivedPaynet = paynetId.isNotEmpty &&
        receipt.payment.any(
          (p) => p.payId.replaceFirst('@', '').trim() == paynetId,
        );

    debugPrint(
        '======= saleOnOFD | receivedPaynet: $receivedPaynet | paynetId: "$paynetId" =======');

    String token = "DXJFX32CN1296678504F2";
    String staff = Pref.getString(PrefKeys.cashierName, "not initialized");
    String? compname = Pref.getString(PrefKeys.organizationName, "not initialized");
    String? companyAdress = Pref.getString(PrefKeys.serviceAddress, "not initialized");

    if (receipt.refundInfo == null || receipt.refundInfo == 'null') {
      receipt.refundInfo = null;
    }

    String terId = Pref.getString(PrefKeys.terminalID, '');
    double totalPrice = ItemsSingleton.getOfdTotalPrice(receipt.soldItemList);

    // Adminkada markirovkali deb belgilanMAGAN (`is_marking=false`), lekin
    // MXIK'i markirovka ro'yxatida bo'lgan va KM siz qator → fiskalga statik
    // MXIK va bo'sh shtrix-kod ketadi (adminkada MXIK xato kiritilgan holat;
    // aks holda soliq chekni rad etadi). FAQAT fiskal body — `order_pos`
    // (`product_mxik`, `product_barcode`) va savat qatori o'zgarmaydi. Sotuv va
    // vozvrat bir xil. Qarang: lib/changes/domain/marking/fiscal_mxik_fallback.dart
    final String staticMxik = Pref.getString(PrefKeys.mxikCode, '');

    // OFD itemlarini avval MODEL sifatida quramiz (toJson keyin). Shunda
    // yuborishdan oldin §10.2.1 balansini tekshirib/tuzatish imkoni bo'ladi.
    final List<SalingItemModel> ofdItems = receipt.soldItemList.map((e) {
      double discount = _countDiscountOFD(e);
      double other = _countOtherOFD(
        e,
        cashback: receipt.cashback + otherValue,
        totalPrice: totalPrice,
      );
      num price = _countPrice(e);

      final FiscalItemCodes codes = FiscalMxikFallback.resolve(
        isMarkingProduct: _isMarkingInCatalog(e),
        mxik: e.mxik,
        mark: e.mark,
        barcode: e.barcode,
        staticMxik: staticMxik,
      );
      if (codes.substituted) {
        LogHelper.write(
          LogLevel.warn,
          'FISKAL MXIK FALLBACK: "${e.productName}" is_marking=false, '
          "MXIK=${e.mxik} markirovka ro'yxatida, KM yo'q -> "
          "SPIC=${codes.classCode}, Barcode='' (adminkada MXIK tekshirilsin)",
        );
      }

      return SalingItemModel(
        id: e.productId,
        tin: e.commissionTIN,
        label: e.mark ?? '',
        amount: _fiscalAmount(e, isRefund: receipt.isRefund),
        barcode: codes.barcode,
        classCode: codes.classCode,
        name: e.productName.replaceAll(' //blok', ''),
        discount: discount,
        ownerType: e.ownerType,
        other: other,
        vat: _countVat(price, e.vatPercent, discount: discount, other: other),
        vatPercent: e.vatPercent,
        price: price,
        packageCode: e.packageCode,
        packageName: e.packageName,
        commissionInfo: {"TIN": e.commissionTIN ?? "", "PINFL": ""},
      );
    }).toList();

    // §10.2.1 BALANS MAJBURLASH: yarim-so'mli tarozi mahsuloti (masalan
    // 0.29×77950=22605.5) `_countPrice` da yuqoriga, to'lov taqsimotida
    // pastga yaxlitlanib, Σ(Price−Disc) bilan haqiqiy to'lov o'rtasida 1 so'mlik
    // farq qoladi. 100% elektron to'lovda (cashback/click) bu §10.2.1 ni buzadi.
    // Qoldiq aynan muvozanatni buzgan itemlarning o'zidan olinadi — balans
    // allaqachon 0 bo'lsa hech narsa o'zgarmaydi (ishlayotgan sotuvlar xavfsiz).
    // Refund ham himoyalanadi: u ham xuddi shu `_countPrice` yaxlitlashidan
    // o'tadi (hammasi naqd, other=0 — algoritm bunda ham to'g'ri ishlaydi).
    _enforce1021Balance(
      ofdItems,
      receivedCash: receivedCashValue,
      receivedCard: receivedCardValue,
    );

    Map<String, dynamic> receiptMap = {
      'token': token,
      'method': receipt.isRefund ? 'refund' : 'sale',
      "staffName": staff,
      "companyName": compname,
      "companyAddress": companyAdress,
      "printerSize": 80,
      "refundInfo": _refundInfo(receipt),
      "senderInfo": {
        "name": "Invan",
        "sn": Pref.getString(PrefKeys.serialNumber, ""),
        "version": AppConstants.version,
      },
      "otherInfo": {"terminalID": terId},
      "params": {
        if (!receipt.isRefund) ...{'paycheckNumber': receipt.externalId},
        "receivedCash": receivedCashValue,
        "receivedCard": receivedCardValue,
        // Fiskal chek URL'ini provayderga qaytarish bayroqlari — faqat
        // Pass/Go. `receipt.hasClick/...` QR'da ham true (serverga shunday
        // ketadi), QR'da esa provayder to'lov ID'si yo'q.
        "receivedClick": FiscalPaymentSplit.hasPass(
            receipt, Pref.getString(PrefKeys.clickId, "")),
        "receivedUzum": FiscalPaymentSplit.hasPass(
            receipt, Pref.getString(PrefKeys.uzumId, "")),
        "receivedPayme": FiscalPaymentSplit.hasPass(
            receipt, Pref.getString(PrefKeys.paymeId, "")),
        "receivedPaynet": receivedPaynet,
        "receivedDept": receipt.hasDept,
        // ExtraInfo chekning o'zidan: global Pref (`epay_Id` va h.k.) oldingi
        // to'lovdan qolgan bo'lishi mumkin edi. Qarang: ReceiptEpay.
        "externalInfo": {
          "qrPaymentProvider": epay.qrPaymentProvider.toString(),
          "qrPaymentID": epay.qrPaymentId,
          "phoneNumber": epay.phoneNumber,
          "cardType": receipt.cardType ?? Pref.getInt('card_type', 0),
          "cardNumber": receipt.cardNumber ?? '',
          "pptId": receipt.pptId ?? '',
        },
        "items": ofdItems.map((e) => e.toJson()).toList(),
      },
    };

    // print('📤 saleOnOFD | cardType: ${receipt.cardType} | receivedCash: $receivedCashValue | receivedCard: $receivedCardValue');

    return receiptMap;
  }
  /// §10.2.1 shartlarini yuborishdan OLDIN IKKI darajada majburlaydi:
  ///   1) har bir itemda: Other + Discount ≤ Price (per-item invariant —
  ///      buzilsa modul "ошибочные параметры" bilan rad etadi);
  ///   2) chek bo'yicha: Σ(Price − Discount) == ReceivedCash + ReceivedCard + ΣOther.
  ///
  /// Yarim-so'mli tarozi item (masalan 0.29×77950 = 22605.5) OFD narxida
  /// yuqoriga, to'lov taqsimotida pastga yaxlitlanib 1 so'm farq qoldiradi.
  /// 100% elektron to'lovda (naqd=karta=0) modul aniq tenglikni talab qiladi.
  ///
  /// Y24996 saboqlari: qoldiqni IXTIYORIY (eng qimmat) itemga yuklash ishlamaydi —
  /// 100% elektronda har itemning Other'i Price'iga teng, shuning uchun boshqa
  /// itemga tegish per-item invariantni buzadi va xato shunchaki ko'chadi.
  /// To'g'ri yo'l: qoldiqni aynan muvozanatni buzgan itemlardan (δ = Price −
  /// Discount − Other > 0) olish — narxlari δ dan oshirmay kamaytiriladi.
  /// Matematik kafolat: residual = Σδ − (naqd+karta) ≤ Σδ, ya'ni doim yetadi.
  /// Qoldiq 0 ⇒ NO-OP. Hammasi tiyinda (Price/Other allaqachon ×100).
  static void _enforce1021Balance(
    List<SalingItemModel> items, {
    required double receivedCash,
    required double receivedCard,
  }) {
    if (items.isEmpty) return;

    // DIQQAT: `it.discount` getter'i List<DiscountModel>? deb tiplangan, lekin
    // unga double saqlanadi → getter'ni o'qish cast-crash beradi. Shuning
    // uchun xom qiymatni toJson() orqali olamiz.
    num discountOf(SalingItemModel it) {
      final dynamic d = it.toJson()['discount'];
      return d is num ? d : 0;
    }

    // Itemning "naqd ulushi": δ = Price − Discount − Other (butun tiyinga
    // yaxlitlab float changini yo'qotamiz).
    num deltaOf(SalingItemModel it) =>
        ((it.price ?? 0) - discountOf(it) - (it.other ?? 0)).roundToDouble();

    // ===== 0-BOSQICH: butun tiyinga normallashtirish =====
    // FiscalReceiptModel transformatsiyasi hamma summani `.toInt()` bilan
    // KESADI. Float chang (masalan discount=259869.9999) kesilganda 1 tiyinga
    // siljiydi va modul tenglamasi biz balanslagandan boshqacha chiqadi.
    // Avval hamma pul maydonini butun tiyinga yaxlitlaymiz — shunda `.toInt()`
    // hech narsani o'zgartirmaydi va modul AYNAN biz balanslagan sonlarni ko'radi.
    for (final it in items) {
      it.price = (it.price ?? 0).roundToDouble();
      it.other = (it.other ?? 0).roundToDouble();
      it.discount = discountOf(it).roundToDouble();
      // VAT'ga tegmaymiz: u balans tenglamasiga kirmaydi va kasrli VAT
      // azaldan yuborilib kelinadi (transform kesadi, modul qabul qiladi).
    }

    // ===== 1-BOSQICH (per-item): Other hech qachon Price − Discount'dan =====
    // oshmasin. Taqsimot yaxlitlashi oshirib yuborgan bo'lsa — qirqamiz.
    for (final it in items) {
      final num p = it.price ?? 0;
      final num d = discountOf(it);
      final num payable = (p - d) < 0 ? 0 : (p - d);
      if ((it.other ?? 0) > payable) {
        it.other = payable;
        it.vat = _countVat(p, it.vatPercent ?? 0, discount: d, other: payable);
      }
    }

    // ===== 2-BOSQICH (global balans) =====
    num sumPrice = 0, sumDiscount = 0, sumOther = 0;
    for (final it in items) {
      sumPrice += it.price ?? 0;
      sumDiscount += discountOf(it);
      sumOther += it.other ?? 0;
    }
    final num residual = ((sumPrice - sumDiscount) -
            (receivedCash + receivedCard + sumOther))
        .roundToDouble();
    if (residual == 0) return; // balans joyida — tegmaymiz

    // XAVFSIZLIK CHEGARASI: farq faqat YAXLITLASH o'lchamida bo'lsa to'g'rilaymiz.
    // 500 so'mdan KATTA farq = boshqa bug (yaxlitlash emas) → jimgina narxga yopib
    // YASHIRMAYMIZ, OFD'ga o'z holicha ketsin (xato ko'rinib qolsin).
    const num maxRoundingTiyin = 500 * 100; // 500 so'm = 50000 tiyin
    if (residual.abs() > maxRoundingTiyin) return;

    final List<int> idx = List<int>.generate(items.length, (i) => i);

    if (residual > 0) {
      // Tovar jami to'lovdan ko'p. Qoldiqni δ > 0 bo'lgan itemlardan olamiz
      // (aynan buzganlar, eng kattasidan boshlab) — narx δ dan oshirmay
      // kamayadi, per-item invariant saqlanadi, OFD jami = to'langan summa.
      idx.sort((a, b) => deltaOf(items[b]).compareTo(deltaOf(items[a])));
      num remaining = residual;
      for (final i in idx) {
        if (remaining <= 0) break;
        final it = items[i];
        final num delta = deltaOf(it);
        if (delta <= 0) break; // kamayish tartibida — davomi ham ≤ 0
        final num take = delta < remaining ? delta : remaining;
        it.price = (it.price ?? 0) - take;
        it.vat = _countVat(
          it.price ?? 0,
          it.vatPercent ?? 0,
          discount: discountOf(it),
          other: it.other ?? 0,
        );
        remaining -= take;
      }
    } else {
      // To'lov tovar jamidan ko'p (faqat naqd/karta bor holatda bo'ladi) —
      // Other'ni kamaytiramiz: to'lov nisbati elektron'dan naqdga o'tadi,
      // per-item invariant faqat mustahkamlanadi.
      idx.sort((a, b) => (items[b].other ?? 0).compareTo(items[a].other ?? 0));
      num remaining = -residual;
      for (final i in idx) {
        if (remaining <= 0) break;
        final it = items[i];
        final num o = it.other ?? 0;
        if (o <= 0) break; // kamayish tartibida — davomi ham ≤ 0
        final num take = o < remaining ? o : remaining;
        it.other = o - take;
        it.vat = _countVat(
          it.price ?? 0,
          it.vatPercent ?? 0,
          discount: discountOf(it),
          other: it.other ?? 0,
        );
        remaining -= take;
      }
    }
  }

  /// Fiskal `Amount` (miqdor × 1000).
  ///
  /// Vozvrat blok qatori dona hisobida (`value = boxValue × blok`). Sotuvda esa
  /// blok bitta pozitsiya — `Amount 1000`, `Price` = blok narxi, `Label` = blok
  /// KM. Blok KM'li vozvrat qatori sotuvdagi shaklda qaytadi: `blok soni × 1000`
  /// (`Price` o'zgarmaydi — `value × dona narxi` = blok narxi). KM'siz blok
  /// vozvrati avvalgidek dona hisobida.
  static num _fiscalAmount(ReceiptModelSoldItem4 e, {required bool isRefund}) {
    if (isRefund &&
        e.saleType == 2 &&
        e.boxQuantity > 0 &&
        (e.mark?.isNotEmpty ?? false)) {
      return e.boxQuantity * 1000;
    }
    return e.value * 1000;
  }

  static num _countPrice(ReceiptModelSoldItem4 e) {
    if (e.realPrice > e.price) {
      return UtilFunctions.roundToNearest(e.value * e.realPrice) * 100;
    }
    return UtilFunctions.roundToNearest(e.value * e.price) * 100;
  }

  /// Fiskal `VAT` (tiyinda). QQS bazasi = `Price − Discount − Other`.
  ///
  /// `Price` chegirmaSIZ qator summasi (`_countPrice`), shuning uchun chegirma
  /// ALBATTA ayriladi. 2026-09-24 gacha `Discount` ayrilmasdan hisoblanardi:
  /// 50 000 so'mlik tovar 30 000 chegirma bilan 20 000 ga sotilsa, soliqqa
  /// QQS 50 000 dan (5 357) ketardi, to'g'risi 20 000 dan (2 143).
  ///
  /// Rasmiy FiscalDriveService misoli: Price 100000, Discount 50000,
  /// VATPercent 12 → VAT 5357 = (100000 − 50000) × 12 / 112.
  ///
  /// `Other` — xaridordan olinmagan qism (cashback va h.k., `_countOtherOFD`),
  /// u ham bazaga kirmaydi: 100% cashback → VAT 0. Baza `_enforce1021Balance`
  /// dagi δ bilan bir xil, shuning uchun balans tuzatilganda ham mos qoladi.
  /// Hammasi tiyinda; manfiy chiqsa 0.
  static num _countVat(
    num price,
    num nds, {
    required num discount,
    required num other,
  }) {
    num n = (price - discount - other) * nds / (100 + nds);
    return n < 0 ? 0 : n;
  }

  static _refundInfo(ReceiptModel4 receipt) {
    if (receipt.refundInfo == null) {
      return null;
    }
    Info info = Info.fromJson(jsonDecode(receipt.refundInfo!));
    return {
      "terminalId": info.terminalId,
      "receiptSeq": int.tryParse(info.receiptSeq ?? "0") ?? 0,
      "dateTime": int.tryParse(info.dateTime ?? "0") ?? 0,
      "fiscalSign": info.fiscalSign,
    };
  }

  static double countDiscounts(ReceiptModel4 receiptModel4) {
    List<ReceiptModelSoldItem4> soldItems = receiptModel4.soldItemList;
    double discountAmount = 0;
    for (int i = 0; i < soldItems.length; i++) {
      for (int n = 0; n < soldItems[i].discount.length; n++) {
        discountAmount += (soldItems[i].discount[n].total * soldItems[i].value);
      }
    }
    return discountAmount;
  }

  static double _countDiscountOFD(ReceiptModelSoldItem4 v) {
    // Discount = narq kamayishi × miqdor (realPrice - discounted price) × value
    // Bu formula barcha holatlar uchun to'g'ri:
    // - marking (value=1), oddiy mahsulot (value>1), BuyXGetX, BuyXGetY, foiz chegirma
    double discountAmount = (v.realPrice - v.price) * v.value;
    if (discountAmount < 0) discountAmount = 0;
    return discountAmount * 100;
  }


  /// Qatorga tushadigan `Other` (tiyinda). Taqsimot qog'oz chek bilan bir
  /// xil — `ReceiptVat.otherShare` (so'mda) × 100.
  static double _countOtherOFD(
    ReceiptModelSoldItem4 v, {
    num cashback = 0,
    double totalPrice = 0,
  }) {
    return ReceiptVat.otherShare(
          v,
          otherTotal: cashback.toDouble(),
          receiptTotal: totalPrice,
        ) *
        100;
  }
  // static Map<String, dynamic> fromReceipt4ToClick({
  //   required Map<String, dynamic> receipt,
  // }) {
  //   Map<String, dynamic> params = receipt['params'];
  //   List<Map<String, dynamic>> items = params['items'];

  //   var clickData = {
  //     "service_id": Pref.getInt(PrefKeys.serviceId, -1),
  //     "payment_id": num.tryParse(ClickService.paymentId ?? ''),
  //     "items": List.generate(items.length, (index) {
  //       Map<String, dynamic> map = {};
  //       Map<String, dynamic> item = items[index];
  //       num price = item['price'];
  //       num amount = item['amount'];

  //       map['Name'] = item['name'];
  //       map['Barcode'] = item['barcode'];
  //       map['Labels'] = [item['label']];
  //       map['SPIC'] = item['classCode'];
  //       map['Units'] = 123;
  //       map['PackageCode'] = '';
  //       map['GoodPrice'] = price;
  //       map['Price'] = (price * (amount / 1000)).toInt();
  //       map['Amount'] = item['amount'];
  //       map['VAT'] = item['vat'];
  //       map['VATPercent'] = item['vatPercent'];
  //       map['Discount'] = item['discount'];
  //       map['Other'] = item['other'];

  //       // ← ENG MUHIM: Click uchun ham ARRAY qilamiz
  //       map['CommissionInfo'] = item['commissionInfo'] is List
  //           ? item['commissionInfo']
  //           : (item['commissionInfo'] != null
  //               ? [item['commissionInfo']]
  //               : [{"TIN": item['commissionTIN'] ?? "", "PINFL": ""}]);

  //       return map;
  //     }),
  //   };

  //   return clickData;
  // }
  /// [clickPaymentId] — shu chekning Click Pass to'lov ID'si
  /// (`ReceiptEpay.clickPaymentId`), xotiradagi oxirgi to'lovniki emas.
  static Map<String, dynamic> fromReceipt4ToClick({
    required Map<String, dynamic> receipt,
    required String clickPaymentId,
  }) {
    Map<String, dynamic> params = receipt['params'];
    List<Map<String, dynamic>> items = params['items'];

    var clickData = {
      "service_id": Pref.getInt(PrefKeys.serviceId, -1),
      "payment_id": num.tryParse(clickPaymentId),
      "items": List.generate(items.length, (index) {
        Map<String, dynamic> map = {};
        Map<String, dynamic> item = items[index];
        num price = item['price'];
        num amount = item['amount'];
        map['Name'] = item['name'];
        map['Barcode'] = item['barcode'];
        map['Labels'] = [item['label']];
        map['SPIC'] = item['classCode'];
        map['Units'] = 123;
        map['PackageCode'] = '';
        map['GoodPrice'] = price;
        map['Price'] = (price * (amount / 1000)).toInt();
        map['Amount'] = item['amount'];
        map['VAT'] = item['vat'];
        map['VATPercent'] = item['vatPercent'];
        map['Discount'] = item['discount'];
        map['Other'] = item['other'];
        map['CommissionInfo'] = {
          'TIN': item['commissionTIN'],
          'PINFL': '',
        };
        return map;
      }),
    };

    return clickData;
  }

}
