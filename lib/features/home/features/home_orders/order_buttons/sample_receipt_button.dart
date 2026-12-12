import 'package:flutter/material.dart';
import 'package:invan2/changes/domain/receipt/sample_receipt_builder.dart';
import 'package:invan2/changes/providers/ordering/sample_receipt_action.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/utils/utils.dart';
import 'package:invan2/widgets/my_snackbar.dart';
import 'package:provider/provider.dart';

/// Savat ostidagi "Obrazets chek" tugmasi: savatdagi mahsulotlardan sotuvsiz
/// namuna chek chiqaradi. Savat o'zgarmaydi — kassir keyin odatdagidek
/// sotuvni davom ettiradi.
class SampleReceiptButton extends StatefulWidget {
  const SampleReceiptButton({super.key});

  @override
  State<SampleReceiptButton> createState() => _SampleReceiptButtonState();
}

class _SampleReceiptButtonState extends State<SampleReceiptButton> {
  bool _printing = false;

  Future<void> _onPressed() async {
    final loc = AppLocalizations.of(context)!;
    final bool uz = loc.ha == 'Ha';
    final provider = Provider.of<OrderingProvider4>(context, listen: false);
    setState(() => _printing = true);
    final result = await provider.printSampleReceipt();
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
        msg = uz ? "Obrazets chekni chop etishda xato" : "Ошибка печати образца";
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
    final Color fg = Theme.of(context).canvasColor;

    return MaterialButton(
      key: const Key('sample_receipt_button'),
      focusNode: FocusNode(skipTraversal: true),
      elevation: 0,
      color: Theme.of(context).colorScheme.background,
      disabledColor: Theme.of(context).colorScheme.background.withOpacity(.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SizeConfig.v * .8),
        side: BorderSide(
          color: fg.withOpacity(enabled ? .6 : .2),
          width: 2,
        ),
      ),
      onPressed: enabled ? _onPressed : null,
      child: _printing
          ? SizedBox(
              width: SizeConfig.v * 3,
              height: SizeConfig.v * 3,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.receipt_long_outlined,
                  size: SizeConfig.v * 3.2,
                  color: fg.withOpacity(enabled ? 1 : .4),
                ),
                SizedBox(height: SizeConfig.v * .4),
                Text(
                  uz ? "Obrazets\nchek" : "Образец\nчека",
                  textAlign: TextAlign.center,
                  style: MyThemes.txtStyle(
                    color: fg.withOpacity(enabled ? 1 : .4),
                    fontSize: 2.2,
                  ),
                ),
              ],
            ),
    );
  }
}
