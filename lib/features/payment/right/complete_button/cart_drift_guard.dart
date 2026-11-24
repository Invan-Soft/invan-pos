import 'package:flutter/material.dart';
import 'package:invan2/changes/domain/receipt/payment_cart_drift.dart';
import 'package:invan2/changes/providers/ordering_provider_4.dart';
import 'package:invan2/utils/helpers/money_formatter.dart';
import 'package:invan2/utils/l10n/app_localizations.dart';
import 'package:invan2/widgets/my_snackbar.dart';

/// To'lov sahifasidagi ikkala yakunlash yo'li (fiskal "Yakunlash" va OFD'siz
/// "Oddiy chek") sotuvni boshlashdan oldin chaqiradi. To'lov sahifasi
/// ochilgandan keyin savat jami o'zgargan bo'lsa summa savatga tenglanadi,
/// kassirga xabar chiqadi va `true` qaytadi — chaqiruvchi sotuvni BOSHLAMAYDI
/// (kassir sahifada qoladi, "Qoldi" ni oladi). Qarang: `PaymentCartDrift`.
bool stopIfCartChangedSincePaymentOpened(
  BuildContext context,
  OrderingProvider4 ordering,
) {
  final double drift = ordering.resyncPaymentTotalIfCartChanged();
  if (drift == 0) return false;

  final AppLocalizations loc = AppLocalizations.of(context)!;
  ScaffoldMessenger.of(context).showSnackBar(
    mySnackBar(
      context,
      duration: 6000,
      msg: PaymentCartDrift.message(
        drift: drift,
        newTotal: ordering.getTotalPaymentPrice,
        isUz: loc.ha == 'Ha',
        format: MoneyFormatter.formatter.format,
      ),
    ),
  );
  return true;
}
