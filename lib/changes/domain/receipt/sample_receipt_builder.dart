// Obrazets (namuna) chek: savatdagi mahsulotlardan SOTUVSIZ chek modeli.
//
// Kassir savatga mahsulot qo'shadi va "Obrazets" tugmasini bosadi — chek
// sotuv chekiga o'xshab chiqadi, lekin sotuv bo'lmaydi.
//
// Sotuv yo'lidan (ReceiptBuilder.build + ReceiptSingleton4.toOBJECTBOX)
// ATAYLAB farqlari:
//   * chek raqami (`PrefKeys.checkNo`, `getCheckNo`) OLINMAYDI — keyingi
//     sotuv raqami o'zgarmaydi, adminkada "yo'qolgan" chek raqami bo'lmaydi;
//   * ObjectBox'ga yozilmaydi, serverga ham, fiskal modulga ham ketmaydi —
//     X/Z hisobot va smena summalari o'zgarmaydi;
//   * savat qatorlari NUSXA qilinadi: chegirma normalizatsiyasi va
//     konsolidatsiya qatorlarni o'zgartiradi (singleDiscount, value, price,
//     mark), obrazets esa savatga tegmasligi kerak;
//   * kassir xizmat vaqti (`CashierServiceTimeService.takeStartedTime`) va
//     "tepa" chegirma holati (`DiscountTypeStatus`) o'zgartirilmaydi — ular
//     keyingi haqiqiy sotuvga tegishli.
//
// BU YERDA YO'Q: BuildContext, chop etish, tarmoq, ObjectBox.
//
// Testlar: test/sample_receipt_test.dart

import 'package:intl/intl.dart';
import 'package:invan2/changes/domain/marking/mark_cleaner.dart';
import 'package:invan2/changes/domain/receipt/receipt_builder.dart';
import 'package:invan2/changes/models/six_client_model.dart';
import 'package:invan2/changes/models/supplier_model.dart';
import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/singleton/receipt_singleton_4.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';

class SampleReceiptBuilder {
  const SampleReceiptBuilder._();

  /// Savatda obrazets chiqarsa bo'ladigan narsa bormi: o'chirilmagan qator
  /// bor va jami summa musbat (to'lov tugmasi bilan bir xil shart).
  static bool canBuild(SixClientModel4 sixClient) {
    final rows = _activeRows(sixClient);
    return rows.isNotEmpty && ItemsSingleton.getTotalPrice(rows) > 0;
  }

  /// Joriy savatdan obrazets chek modeli. [sixClient] qatorlari o'zgarmaydi.
  ///
  /// [isTpEdited] — sotuv chekidagi bilan bir xil global holat (provider
  /// uzatadi); chegirma qatorlari sotuv chekidagidek chiqishi uchun.
  ///
  /// [sellerId] / [sellerName] — chekdagi "Sotuvchi". Berilmasa joriy kassir
  /// (prefdan). Ruxsatsiz kassir o'rniga parol kiritgan xodim uzatiladi
  /// (qarang: SampleReceiptAccess).
  static ReceiptModel4 build({
    required SixClientModel4 sixClient,
    required SupplierModel? selectedSupplier,
    required bool isTpEdited,
    DateTime? now,
    String? sellerId,
    String? sellerName,
  }) {
    final DateTime at = now ?? DateTime.now();
    final List<ReceiptModelSoldItem4> source = _activeRows(sixClient);
    // Jami — bosh sahifadagi "Итого" va to'lov sahifasiga o'tishdagi bilan
    // bir xil formula (asl qatorlar bo'yicha, nusxa qilishdan oldin).
    final double total = ItemsSingleton.getTotalPrice(source);

    final client = sixClient.selectedClient;
    String clientName = client?.firstName ?? "";
    if (selectedSupplier != null) {
      clientName = selectedSupplier.supplierCompanyName.isNotEmpty
          ? selectedSupplier.supplierCompanyName
          : selectedSupplier.name;
    }

    final receipt = ReceiptModel4(
      newid: "",
      clientPhone: client?.phoneNumber ?? "",
      cashierId: sellerId ?? Pref.getString(PrefKeys.cashierId, ""),
      supplierId: selectedSupplier?.id ?? "",
      cashierName: sellerName ?? Pref.getString(PrefKeys.cashierName, ""),
      date: at.millisecondsSinceEpoch,
      isRefund: false,
      // Raqamsiz: sotuv hisoblagichi (PrefKeys.checkNo) ishlatilmaydi.
      externalId: "",
      createdDate: DateFormat('yyyy-MM-dd HH:mm:ss').format(at.toUtc()),
      totalPrice: total,
      discountVat: 0,
      discountID: "",
      uploaded: false,
      rejected: false,
      clientName: clientName,
      clientId: client?.id ?? "",
      cashback: 0,
      sdacha: 0,
      returnForCheck: "",
      posName: Pref.getString(PrefKeys.posName, ""),
      isDonate: false,
      cashboxId: Pref.getString(PrefKeys.activatedPosId, ""),
      orderId: "",
      orderType: "sample",
      comment: "",
      isShow: false,
      shopId: Pref.getString(PrefKeys.storeId, ""),
      userId: Pref.getString(PrefKeys.userId, ""),
    );

    final rows = source.map(copyRow).toList();
    for (final row in rows) {
      if (row.mark != null && row.mark!.isNotEmpty) {
        row.mark = MarkCleaner.forFiscal(row.mark!);
      }
    }
    receipt.soldItemList.addAll(rows);

    // Sotuv cheki bilan bir xil ko'rinish: chegirma qatorlari va bir xil
    // mahsulot (blok + dona) qatorlarini birlashtirish — NUSXALAR ustida.
    ReceiptBuilder.normalizeItemDiscounts(receipt, isTpEdited: isTpEdited);
    ReceiptSingleton4.consolidateSoldItems(receipt);
    return receipt;
  }

  /// Savat qatorining mustaqil nusxasi. Chegirma yozuvlari (DiscountModel /
  /// ProductDiscountModel) havola bo'lib qoladi — ular faqat o'qiladi.
  static ReceiptModelSoldItem4 copyRow(ReceiptModelSoldItem4 r) {
    final c = ReceiptModelSoldItem4(
      inBox: r.inBox,
      barcode: r.barcode,
      sku: r.sku,
      vatPercent: r.vatPercent,
      vat: r.vat,
      mxik: r.mxik,
      tin: r.tin,
      onlyPrice: r.onlyPrice,
      realPrice: r.realPrice,
      price: r.price,
      cost: r.cost,
      vatName: r.vatName,
      createdTime: r.createdTime,
      value: r.value,
      productId: r.productId,
      productName: r.productName,
      sellerId: r.sellerId,
      soldBy: r.soldBy,
      singleDiscount: r.singleDiscount,
      ownerType: r.ownerType,
      isDeleted: r.isDeleted,
      commissionTIN: r.commissionTIN,
      mxikError: r.mxikError,
      totalDiscountPrice: r.totalDiscountPrice,
      mark: r.mark,
      refundItemId: r.refundItemId,
      marking: r.marking,
      discountPercent: r.discountPercent,
      isPriceChanged: r.isPriceChanged,
      isPriceOnlyChanged: r.isPriceOnlyChanged,
      isKg: r.isKg,
      packageCode: r.packageCode,
      packageName: r.packageName,
      isFreeGift: r.isFreeGift,
      productType: r.productType,
      productPackage: r.productPackage,
      saleType: r.saleType,
      boxValue: r.boxValue,
      boxQuantity: r.boxQuantity,
      boxMark: r.boxMark,
    );
    c.orderId = r.orderId;
    c.discount.addAll(r.discount);
    c.productDiscount.addAll(r.productDiscount);
    return c;
  }

  static List<ReceiptModelSoldItem4> _activeRows(SixClientModel4 sixClient) =>
      sixClient.orderedProducts
          .where((p) => !(p.isDeleted ?? false))
          .toList();
}
