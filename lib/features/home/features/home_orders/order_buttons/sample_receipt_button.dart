import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_access.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_builder.dart';
import 'package:invan2/changes/providers/ordering/sample_receipt_action.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/features/hive_repository/hive_boxes.dart';
import 'package:invan2/features/home/bloc/barcode_listener_bloc/bl_bloc.dart';
import 'package:invan2/features/home/features/operation_on_product/delete_item/input_alert_dialog.dart';
import 'package:invan2/utils/utils.dart';
import 'package:invan2/widgets/my_snackbar.dart';
import 'package:provider/provider.dart';

/// Tepadagi panel (AppBar) "Obrazets chek" tugmasi: savatdagi mahsulotlardan
/// sotuvsiz namuna chek chiqaradi. Savat o'zgarmaydi — kassir keyin
/// odatdagidek sotuvni davom ettiradi.
///
/// Sozlamada yoqiladi (`SettingsProvider.showSampleReceiptButton`).
/// Ruxsat: mahsulot o'chirish (`deletePrice`). Ruxsati yo'q kassirdan shu
/// ruxsati bor xodimning paroli so'raladi; chekda "Sotuvchi" — o'sha xodim.
class SampleReceiptButton extends StatefulWidget {
  const SampleReceiptButton({super.key});

  /// Shu kenglikdan tor oynada tugmada faqat ikonka (yozuv tooltip'da).
  static const double compactBelowWidth = 1280;

  @override
  State<SampleReceiptButton> createState() => _SampleReceiptButtonState();
}

class _SampleReceiptButtonState extends State<SampleReceiptButton> {
  bool _printing = false;

  /// Ruxsati bor xodimning parolini so'raydi. Bekor qilinsa null.
  Future<Employee?> _askApprover() async {
    final BlBloc blBloc = BlocProvider.of<BlBloc>(context, listen: false);
    // Parol oynasi ochiq turganda skaner savatga mahsulot qo'shmasin.
    blBloc.add(BlStatusChangedEvent(
      status: BLStatus.other,
      where: "sample_receipt_button.dart askApprover",
    ));
    bool done = false;
    final Employee? approver = await showDialog<Employee>(
      context: context,
      builder: (dialogContext) => InputAlertDialog(
        accessCheck: SampleReceiptAccess.canPrint,
        onValueEntered: (employee) {
          // Kiritish (4/5 belgi) va magnit karta ikki marta chaqirishi
          // mumkin — oyna bir marta yopiladi.
          if (done) return;
          done = true;
          Navigator.of(dialogContext).pop(employee);
        },
      ),
    );
    blBloc.add(BlStatusChangedEvent(
      status: BLStatus.home,
      where: "sample_receipt_button.dart askApprover",
    ));
    return approver;
  }

  Future<void> _onPressed() async {
    final loc = AppLocalizations.of(context)!;
    final bool uz = loc.ha == 'Ha';
    final provider = Provider.of<OrderingProvider4>(context, listen: false);

    Employee? approvedBy;
    if (!SampleReceiptAccess.canPrint(HiveBoxes.getCurrentEmployee)) {
      approvedBy = await _askApprover();
      if (approvedBy == null || !mounted) return;
    }

    setState(() => _printing = true);
    final result = await provider.printSampleReceipt(approvedBy: approvedBy);
    if (!mounted) return;
    setState(() => _printing = false);
    String? msg;
    switch (result) {
      case SampleReceiptResult.printed:
        msg = uz
            ? "Obrazets chek chiqarildi (sotuv qilinmadi)"
            : "Образец чека напечатан (продажа не проведена)";
        break;
      case SampleReceiptResult.noPrinter:
        msg = uz
            ? "Printer tanlanmagan — obrazets chek chiqmadi"
            : "Принтер не выбран — образец не напечатан";
        break;
      case SampleReceiptResult.emptyCart:
        msg = uz ? "Savat bo'sh" : "Корзина пуста";
        break;
      case SampleReceiptResult.failed:
        msg =
            uz ? "Obrazets chekni chop etishda xato" : "Ошибка печати образца";
        break;
      case SampleReceiptResult.busy:
        msg = null;
        break;
    }
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        mySnackBar(context, msg: msg, duration: 3000),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final bool uz = loc.ha == 'Ha';
    final provider = Provider.of<OrderingProvider4>(context);
    final bool enabled =
        !_printing && SampleReceiptBuilder.canBuild(provider.getCurrentClient);
    final Color fg =
        Theme.of(context).canvasColor.withOpacity(enabled ? 1 : .4);
    final String label = uz ? "Obrazets chek" : "Образец чека";
    // Tor ekranda (masalan 1024×768) yozuv mijoz tablarini siqib qo'ymasin —
    // faqat ikonka, yozuv tooltip'da.
    final bool compact = MediaQuery.sizeOf(context).width <
        SampleReceiptButton.compactBelowWidth;

    final Widget button = Padding(
      padding: EdgeInsets.symmetric(vertical: SizeConfig.v * 1.4),
      child: OutlinedButton(
        key: const Key('sample_receipt_button'),
        focusNode: FocusNode(skipTraversal: true),
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          padding: EdgeInsets.symmetric(horizontal: SizeConfig.h * .8),
          side: BorderSide(color: fg.withOpacity(enabled ? .6 : .3), width: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SizeConfig.v * .8),
          ),
        ),
        onPressed: enabled ? _onPressed : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _printing
                ? SizedBox(
                    width: SizeConfig.v * 2.6,
                    height: SizeConfig.v * 2.6,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                : Icon(
                    Icons.receipt_long_outlined,
                    size: SizeConfig.v * 3,
                    color: fg,
                  ),
            if (!compact) ...[
              SizedBox(width: SizeConfig.h * .4),
              Text(
                label,
                style: MyThemes.txtStyle(color: fg, fontSize: 2.2),
              ),
            ],
          ],
        ),
      ),
    );
    return compact ? Tooltip(message: label, child: button) : button;
  }
}
