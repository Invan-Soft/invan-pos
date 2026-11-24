// To'lov sahifasidagi jami va savatning joriy jami mosligi — "Yakunlash"
// bosilganda, chek fiskalga ketishidan OLDINgi oxirgi to'siq.
//
// Nega kerak: to'lov sahifasi summani ochilganda BIR MARTA oladi
// (`goToPaymentPage` → `initPaymentPageValues`). Sahifa ochiq turganda savat
// o'zgarsa, "Qoldi" eskicha qoladi: kassir eski summani oladi, fiskalga esa
// yangi qatorlar ketadi → OFD §10.2.1 ("не соблюдаются условия уравнения")
// rad etadi. Do'kondagi hodisalar (hammasi Tiin Optom):
//   - 2026-10-07: mijoz tanlandi → diskont qayta hisoblandi (karta ortiqcha);
//   - 2026-11-16 va 2026-11-24 (Kassa 7): mijoz oynasidan keyin skaner bosh
//     sahifaga qaytib, mahsulot savatga tushdi (24-noyabr: Чипсы БУЛЬБА 2-dona,
//     farq 5 990 so'm).
// Skaner yo'li alohida yopilgan (`OrderingProvider4.isPaymentPageOpen`). Bu
// to'siq har qanday boshqa yo'l uchun: summa savatga tenglanadi va kassir
// "Qoldi" ni ko'radi.
//
// Ikkala jami ham BIR funksiyadan (`ItemsSingleton.getTotalPrice`, qator
// bo'yicha butun so'mga yaxlitlangan) — savat o'zgarmagan bo'lsa farq aynan 0,
// shuning uchun to'siq odatdagi sotuvni hech qachon to'xtatmaydi.
//
// Testlar: test/tolov_sahifasi_skaner_test.dart

import 'package:invan2/features/get_products/singletons/items_singleton.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';

class PaymentCartDrift {
  const PaymentCartDrift._();

  /// Ikkala jami butun so'mga yaxlitlangan — bundan kichik farq suzuvchi
  /// nuqta changi, o'zgarish emas.
  static const double tolerance = 0.5;

  /// Savat jami − to'lov sahifasi jami (so'mda). 0 — mos.
  /// Musbat — savatga qo'shilgan (kam to'lanadi), manfiy — kamaygan.
  static double of({
    required num pageTotal,
    required List<ReceiptModelSoldItem4> cart,
  }) {
    final double drift = ItemsSingleton.getTotalPrice(cart) - pageTotal;
    return drift.abs() < tolerance ? 0 : drift;
  }

  /// Kassirga ko'rsatiladigan xabar. [newTotal] — yangilangan jami.
  static String message({
    required double drift,
    required num newTotal,
    required bool isUz,
    required String Function(num) format,
  }) {
    final String diff = '${drift > 0 ? '+' : '−'}${format(drift.abs())}';
    final String total = format(newTotal);
    return isUz
        ? "Savat o'zgardi: to'lov sahifasi ochilgandan keyin jami $diff so'mga "
            "o'zgardi. Yangi jami: $total. To'lovni tekshirib, qayta yakunlang."
        : 'Корзина изменилась после открытия оплаты: итог $diff сум. '
            'Новый итог: $total. Проверьте оплату и завершите снова.';
  }
}
