// Obrazets chek amali: joriy savatdan sotuvsiz namuna chek chop etadi.
//
// Chek modeli `SampleReceiptBuilder` da (savatga tegmaydi, chek raqamini
// olmaydi); bu yerda faqat qayta-bosish himoyasi, chop etish va log.
//
// Testlar: test/sample_receipt_test.dart

import 'package:flutter/foundation.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_builder.dart';
import 'package:invan2/changes/models/six_client_model.dart';
import 'package:invan2/changes/models/supplier_model.dart';
import 'package:invan2/changes/services/log_helper.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';
import 'package:invan2/features/printing/methods/printing_methods.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';

enum SampleReceiptResult {
  /// Chop etildi (yoki macOS'da PDF'ga saqlandi).
  printed,

  /// Savat bo'sh yoki jami 0 — chiqaradigan narsa yo'q.
  emptyCart,

  /// Printer tanlanmagan / ulanmagan.
  noPrinter,

  /// Oldingi obrazets hali chop etilmoqda — ikkinchi bosish e'tiborsiz.
  busy,

  /// Chop etishda kutilmagan xato.
  failed,
}

class SampleReceiptAction {
  /// Chop etish funksiyasi. Testlarda printer o'rniga almashtiriladi.
  @visibleForTesting
  static Future<bool> Function(ReceiptModel4 receipt) printer =
      (receipt) => PrintingMethods.printCheck(receipt, 0, isSample: true);

  bool _busy = false;
  bool get isBusy => _busy;

  Future<SampleReceiptResult> run({
    required SixClientModel4 sixClient,
    required SupplierModel? selectedSupplier,
    required bool isTpEdited,
  }) async {
    if (_busy) return SampleReceiptResult.busy;
    if (!SampleReceiptBuilder.canBuild(sixClient)) {
      return SampleReceiptResult.emptyCart;
    }
    _busy = true;
    ReceiptModel4? receipt;
    SampleReceiptResult result;
    try {
      receipt = SampleReceiptBuilder.build(
        sixClient: sixClient,
        selectedSupplier: selectedSupplier,
        isTpEdited: isTpEdited,
      );
      final bool printed = await printer(receipt);
      result =
          printed ? SampleReceiptResult.printed : SampleReceiptResult.noPrinter;
    } catch (e) {
      result = SampleReceiptResult.failed;
      LogHelper.activity('SAMPLE_RECEIPT_ERROR', {'error': e.toString()});
    } finally {
      _busy = false;
    }
    // Obrazets sotuv emas, lekin kim, qachon, nimani chiqarganini bilish uchun
    // (sotuv cheki o'rnida berib yuborilsa) faoliyat logiga yoziladi.
    LogHelper.activity('SAMPLE_RECEIPT_PRINT', {
      'result': result.name,
      'items': receipt?.soldItemList.length ?? 0,
      'total': receipt?.totalPrice ?? 0,
      'cashierId': Pref.getString(PrefKeys.cashierId, ""),
      'client': receipt?.clientName ?? "",
    });
    return result;
  }
}
