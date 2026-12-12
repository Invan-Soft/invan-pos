// Obrazets chek kimga ruxsat: mahsulot o'chirish ruxsati (`deletePrice`,
// adminkada "mahsulotni o'chirish") bor xodimga.
//
// Ruxsati yo'q kassir tugmani bossa — shu ruxsati bor xodimning paroli
// so'raladi (InputAlertDialog, savatdan mahsulot o'chirishdagi bilan bir xil
// tekshiruv). Parol bilan chiqarilgan obrazetsda "Sotuvchi" — parol kiritgan
// xodim, kassir emas.
//
// Testlar: test/sample_receipt_test.dart

import 'package:invan2/features/get_employees/model/employees_find_response.dart';

class SampleReceiptAccess {
  const SampleReceiptAccess._();

  /// [employee] obrazets chekni parolsiz chiqara oladimi.
  static bool canPrint(Employee? employee) =>
      employee?.access?.deletePrice ?? false;

  /// Chekdagi "Sotuvchi" uchun ism — kassir PIN bilan kirganda
  /// `PrefKeys.cashierName` ga yoziladigan bilan bir xil maydon.
  static String sellerName(Employee employee) =>
      employee.user?.firstName ?? "";

  static String sellerId(Employee employee) => employee.user?.id ?? "";
}
