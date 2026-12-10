// Narxi 0 mahsulot: kassirdan narx so'rash va ruxsatni tekshirish (30-task).
//
// Oqim: `ZeroPriceEntryDialog` (eski "narxi belgilanmagan" xabari + narx
// maydoni) → "Qo'shish" → kassirda `editPrice` bo'lsa darhol, aks holda PIN
// oynasi (`InputAlertDialog`, PIN egasida ham `editPrice` shart). PIN rad
// etilsa narx oynasi ochiq qoladi. Natija — yozilgan DONA narx yoki `null`.
//
// Savat qoidalari (mavjud qo'lda narx, qatorga qo'yish) — `ZeroPriceRules`.
// Bu sinf faqat UI va ruxsat; savatga tegmaydi.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invan2/changes/dialogs/zero_price_entry_dialog.dart';
import 'package:invan2/changes/domain/cart/zero_price_rules.dart';
import 'package:invan2/changes/models/product/item_model.dart';
import 'package:invan2/changes/services/log_helper.dart';
import 'package:invan2/features/get_employees/model/employees_find_response.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/home/bloc/barcode_listener_bloc/bl_bloc.dart';
import 'package:invan2/features/home/features/operation_on_product/delete_item/input_alert_dialog.dart';
import 'package:invan2/utils/constants/pref_keys.dart';
import 'package:invan2/utils/helpers/prefs.dart';
import 'package:invan2/utils/l10n/app_localizations.dart';

class ZeroPricePrompt {
  ZeroPricePrompt._();

  /// Narx kiritish oynasidagi ko'rsatma: kg → "1 kg narxi", blok → "1 dona
  /// narxi (blokda N ta)", qolganida oynaning o'z matni.
  static String? unitHint(BuildContext context,
      {bool isKg = false, int boxValue = 0}) {
    final loc = AppLocalizations.of(context);
    final bool isUz = (loc?.ha ?? 'Ha').toLowerCase() == 'ha';
    if (boxValue > 1) {
      return isUz
          ? '1 dona narxini kiriting (blokda $boxValue ta)'
          : 'Введите цену за 1 шт (в блоке $boxValue шт)';
    }
    if (isKg) return isUz ? '1 kg narxini kiriting' : 'Введите цену за 1 кг';
    return null;
  }

  /// Kassirdan narx so'raydi. `null` — bekor qilindi yoki ruxsat berilmadi.
  /// Ikkinchi oyna ochilmasligini chaqiruvchi ta'minlaydi.
  static Future<double?> ask(
    BuildContext context,
    ItemModel product, {
    String? unitHint,
  }) async {

    // Oyna ochiqligida asosiy sahifaning skaner/Backspace tutqichi ishlamasin
    // (Backspace u yerda butun savatni tozalaydi).
    BlBloc? blBloc;
    try {
      blBloc = BlocProvider.of<BlBloc>(context, listen: false);
    } catch (_) {}
    final BLStatus? previousStatus = blBloc?.status;
    blBloc?.add(BlStatusChangedEvent(
        status: BLStatus.other, where: 'ZeroPricePrompt open'));

    Employee? approver;
    try {
      final double? price = await showGeneralDialog<double>(
        context: context,
        barrierDismissible: false,
        pageBuilder: (dialogContext, _, __) => ZeroPriceEntryDialog(
          productName: product.name ?? '',
          unitHint: unitHint,
          onConfirm: (_) async {
            approver = await _approve(dialogContext);
            return approver != null;
          },
        ),
      );

      if (price == null || approver == null) {
        LogHelper.activity('CART_ZERO_PRICE_CANCEL', {
          'name': product.name,
          'barcode': product.barcode,
        });
        return null;
      }

      LogHelper.activity('CART_ZERO_PRICE_SET', {
        'name': product.name,
        'barcode': product.barcode,
        'price': price,
        'cashierId': Pref.getString(PrefKeys.cashierId, ''),
        'approvedById': approver!.user?.id,
        'approvedBy':
            '${approver!.user?.firstName ?? ''} ${approver!.user?.lastName ?? ''}'
                .trim(),
      });
      return price;
    } finally {
      if (blBloc != null && previousStatus != null) {
        blBloc.add(BlStatusChangedEvent(
            status: previousStatus, where: 'ZeroPricePrompt closed'));
      }
    }
  }

  /// Kassirning o'zida `editPrice` bo'lsa so'ralmaydi, aks holda PIN.
  static Future<Employee?> _approve(BuildContext context) async {
    final cashier = HiveBoxes.getCurrentEmployee;
    if (ZeroPriceRules.canSetPrice(cashier)) return cashier;
    return showDialog<Employee?>(
      context: context,
      barrierDismissible: true,
      builder: (pinContext) => InputAlertDialog(
        accessCheck: ZeroPriceRules.canSetPrice,
        onValueEntered: (employee) => Navigator.pop(pinContext, employee),
      ),
    );
  }
}
