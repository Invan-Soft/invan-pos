/*
    Serverda shu QAYTARISH (vozvrat) allaqachon bormi — chek raqami
    (`externalId`) bo'yicha.

    Nega kerak (32-task, Tiin Optom Kassa 6, AH13528, 2026-12-22): vozvrat
    serverga ikki qadamda ketadi (`refund_for_pos_new` → `refund_order_items`).
    2-qadam serverda bajarilib, javobi kassaga yetmasa (30 s timeout, aloqa
    uzilishi) chek `pending` bo'lib navbatda qoladi. Navbat uni keyin qayta
    yuboradi, server esa takrorni tanimaydi (2-qadam tanasida vozvrat raqami
    yo'q) va 400 "refund amount is greater than expected amount ...
    already_refunded=N" qaytaradi. Natijada kassa serverda bor vozvratni
    "rad etildi" deb belgilardi va TG'ga FAIL ketardi.

    Yechim: navbat qayta yuborishdan OLDIN (va server rad etganda) kassaning
    "Cheklar" qidiruvi ishlatadigan `api/v1/order?search=<raqam>` dan
    so'raladi. Shu vozvrat topilsa — u yuborilgan deb belgilanadi.

    Moslik QAT'IY, chunki noto'g'ri "bor" deyish xavfli (vozvrat serverga
    umuman yetmay qoladi):
      * `type == "refund"`;
      * `external_id` aynan shu raqam;
      * kassa (`cashbox.id`) shu kassa — ikkalasi ham ma'lum bo'lsa;
      * server izohi "Refund made from X" bo'lsa, X — shu vozvratning asl
        sotuvi (`returnForCheck`);
      * summa yaqin (yaxlitlash farqi uchun 1 %, kamida 100 so'm).
    Kassa qayta aktivlashib chek hisoblagichi boshidan boshlansa ham (raqam
    takrorlanadi), boshqa sotuvning vozvrati mos kelmaydi.

    Javob olinmasa yoki tushunarsiz bo'lsa — `unknown`: chaqiruvchi eski
    tartibda ishlaydi (yuboradi / rad etadi). Ya'ni bu tekshiruv hech qachon
    avvalgidan yomon natija bermaydi.
*/

import 'dart:convert';

import 'package:invan2/changes/services/api/result_http_model.dart';
import 'package:invan2/changes/services/search_receipt_sevice.dart';
import 'package:invan2/features/hive_repository/tiin/singletons/api/receipt_4/model/receipt_model_4.dart';

enum RefundLookupResult {
  /// Serverda aynan shu vozvrat bor.
  found,

  /// Server javob berdi, shu vozvrat yo'q.
  notFound,

  /// Javob yo'q yoki tushunarsiz — hech narsa aytib bo'lmaydi.
  unknown,
}

class RefundServerLookup {
  RefundServerLookup._();

  /// Server qidiruvi (testda soxtasi qo'yiladi).
  static Future<HttpResult> Function(String receiptNo) search =
      SearchReceiptService.getReceiptss;

  /// Testlar uchun: ishlab chiqarish holatiga qaytarish.
  static void resetForTest() {
    search = SearchReceiptService.getReceiptss;
  }

  /// Server izohidagi asl sotuv raqami: "Refund made from DT35" → "DT35".
  static final RegExp _madeFrom =
      RegExp(r'^\s*refund made from\s+(\S+)\s*$', caseSensitive: false);

  static Future<RefundLookupResult> find(ReceiptModel4 refund) async {
    final String no = refund.externalId.trim();
    if (no.isEmpty) return RefundLookupResult.unknown;

    final HttpResult res;
    try {
      res = await search(no);
    } catch (_) {
      return RefundLookupResult.unknown;
    }
    if (!res.isSuccess) return RefundLookupResult.unknown;

    try {
      final dynamic raw = res.reBytes;
      final String body =
          raw is List<int> ? utf8.decode(raw) : (raw?.toString() ?? '');
      final dynamic decoded = json.decode(body);
      final dynamic data = decoded is Map ? decoded['data'] : null;
      if (data is! List) return RefundLookupResult.unknown;
      for (final dynamic e in data) {
        if (e is Map && matches(refund, Map<String, dynamic>.from(e))) {
          return RefundLookupResult.found;
        }
      }
      return RefundLookupResult.notFound;
    } catch (_) {
      return RefundLookupResult.unknown;
    }
  }

  /// Server chekidagi [order] aynan shu [refund] mi.
  static bool matches(ReceiptModel4 refund, Map<String, dynamic> order) {
    if ((order['type'] ?? '').toString().toLowerCase() != 'refund') {
      return false;
    }

    final String no = refund.externalId.trim().toUpperCase();
    final String serverNo =
        (order['external_id'] ?? '').toString().trim().toUpperCase();
    if (no.isEmpty || serverNo != no) return false;

    final String localCashbox = refund.cashboxId.trim();
    final dynamic cashbox = order['cashbox'];
    final String serverCashbox =
        cashbox is Map ? (cashbox['id'] ?? '').toString().trim() : '';
    if (localCashbox.isNotEmpty &&
        serverCashbox.isNotEmpty &&
        localCashbox != serverCashbox) {
      return false;
    }

    final Match? from =
        _madeFrom.firstMatch((order['comment'] ?? '').toString());
    final String original = refund.returnForCheck.trim().toUpperCase();
    if (from != null &&
        original.isNotEmpty &&
        from.group(1)!.toUpperCase() != original) {
      return false;
    }

    final double localTotal = _localTotal(refund);
    final num? serverTotal = order['total_price'] is num
        ? order['total_price'] as num
        : num.tryParse((order['total_price'] ?? '').toString());
    if (localTotal > 0 && serverTotal != null) {
      final double tolerance =
          (localTotal * 0.01) < 100 ? 100 : localTotal * 0.01;
      if ((serverTotal.toDouble() - localTotal).abs() > tolerance) {
        return false;
      }
    }

    return true;
  }

  static double _localTotal(ReceiptModel4 refund) {
    if (refund.totalPrice > 0) return refund.totalPrice;
    double sum = 0;
    for (final p in refund.payment) {
      sum += p.value;
    }
    return sum;
  }
}
