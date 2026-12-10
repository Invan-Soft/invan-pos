// Narxi 0 bo'lgan mahsulotni savatga qo'shish qoidalari (30-task).
//
// Ilgari narxi 0 mahsulot savatga umuman qo'shilmasdi ("narxi hali
// belgilanmagan" oynasi). Endi kassir shu oynada narx yozadi va mahsulot
// qo'lda narx bilan qo'shiladi. Narx yozishga OPD'dagi asl narxni
// o'zgartirish ruxsati (`editPrice`) kerak: kassirda bo'lmasa PIN so'raladi,
// PIN egasida ham bo'lishi shart.
//
// Qo'lda narx OPD'dagi "asl narx" tahriri bilan bir xil yoziladi
// (`isPriceOnlyChanged`): tier va avto-diskont unga tegmaydi, mahsulotning
// keyingi skanlari (dona/marka/blok) `RowRepricer.applyExistingManualPrice`
// orqali shu narxni oladi.
//
// Sof funksiyalar: dialog va Hive yo'q.
// Testlar: test/zero_price_manual_test.dart

import 'package:invan2/features/get_employees/model/employees_find_response.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';

class ZeroPriceRules {
  const ZeroPriceRules._();

  /// Kiritiladigan narxning eng katta qiymati (raqamlar soni).
  static const int maxDigits = 12;

  /// Xodim narxi 0 mahsulotga narx qo'ya oladimi: OPD'dagi asl narx tahriri
  /// bilan bir xil ruxsat.
  static bool canSetPrice(Employee? employee) =>
      employee?.access?.editPrice == true;

  /// Oynaga yozilgan matndan narx. Bo'sh joy/vergul (formatlash) tashlanadi,
  /// 0 yoki noto'g'ri bo'lsa `null`.
  static double? parse(String text) {
    final digits = text.replaceAll(RegExp(r'[\s,]'), '');
    if (digits.isEmpty || digits.length > maxDigits) return null;
    if (!RegExp(r'^\d+$').hasMatch(digits)) return null;
    final value = double.parse(digits);
    return value > 0 ? value : null;
  }

  /// Savatda shu mahsulotning qo'lda narxli aktiv qatori bo'lsa uning DONA
  /// narxi (blok qatorida blok narxi / boxValue). Bunday qator bo'lsa narx
  /// qayta so'ralmaydi: bir mahsulot = bir narx.
  static double? existingManualUnitPrice(
    List<ReceiptModelSoldItem4> rows,
    String? productId,
  ) {
    if (productId == null || productId.isEmpty) return null;
    for (final e in rows) {
      if (e.productId != productId) continue;
      if (e.isDeleted ?? false) continue;
      if (e.isFreeGift) continue;
      if (!e.isPriceOnlyChanged) continue;
      final factor = (e.saleType == 2 && e.boxValue > 0) ? e.boxValue : 1;
      final unit = e.price / factor;
      if (unit > 0) return unit;
    }
    return null;
  }

  /// Qatorga qo'lda DONA narx qo'yadi (blok qatoriga × boxValue).
  /// OPD'dagi `onlyPriceChanged` bilan bir xil maydonlar: narx = asl narx,
  /// chegirma yo'q, `isPriceOnlyChanged` (tier/diskont tegmaydi).
  static void applyManualPrice(ReceiptModelSoldItem4 row, double unitPrice) {
    final factor = (row.saleType == 2 && row.boxValue > 0) ? row.boxValue : 1;
    final price = unitPrice * factor;
    row.price = price;
    row.onlyPrice = price;
    row.realPrice = price;
    row.singleDiscount = 0;
    row.discountPercent = 0;
    row.discount.clear();
    row.productDiscount.clear();
    row.isPriceOnlyChanged = true;
    row.isPriceChanged = true;
    row.vat =
        price == 0 ? 0 : (price * row.vatPercent) / (100 + row.vatPercent);
  }
}
