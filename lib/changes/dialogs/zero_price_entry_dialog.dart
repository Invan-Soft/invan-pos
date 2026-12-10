// Narxi 0 mahsulot uchun narx kiritish oynasi (30-task).
//
// Eski "narxi hali belgilanmagan" xabari saqlangan, uning ostida narx maydoni
// va raqam tugmalari (sensorli kassa uchun). "Qo'shish" bosilganda
// [ZeroPriceEntryDialog.onConfirm] chaqiriladi: u ruxsatni tekshiradi (kerak
// bo'lsa PIN so'raydi). `true` qaytarsa oyna yozilgan narx bilan yopiladi,
// `false` bo'lsa (PIN rad etildi) oyna ochiq qoladi. "Bekor qilish" → `null`.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:invan2/changes/domain/cart/zero_price_rules.dart';
import 'package:invan2/features/features.dart';
import 'package:invan2/features/lock/lock/view/lock_number_button.dart';
import 'package:invan2/utils/utils.dart';
import 'package:invan2/widgets/default_button.dart';

class ZeroPriceEntryDialog extends StatefulWidget {
  const ZeroPriceEntryDialog({
    super.key,
    required this.productName,
    required this.onConfirm,
    this.unitHint,
  });

  final String productName;

  /// Masalan "1 kg narxi" — narx nimaga yozilayotgani.
  final String? unitHint;

  /// Yozilgan narx bilan chaqiriladi; `true` → oyna shu narx bilan yopiladi.
  final Future<bool> Function(double price) onConfirm;

  @override
  State<ZeroPriceEntryDialog> createState() => _ZeroPriceEntryDialogState();
}

class _ZeroPriceEntryDialogState extends State<ZeroPriceEntryDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _busy = false;

  double? get _price => ZeroPriceRules.parse(_controller.text);

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _setText(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {});
    _focusNode.requestFocus();
  }

  void _append(String digits) {
    final next = _controller.text + digits;
    if (next.length > ZeroPriceRules.maxDigits) return;
    // Boshidagi nollar narxni o'zgartirmaydi, faqat chalg'itadi.
    if (_controller.text.isEmpty && digits.startsWith('0')) return;
    _setText(next);
  }

  void _backspace() {
    final text = _controller.text;
    if (text.isEmpty) return;
    _setText(text.substring(0, text.length - 1));
  }

  Future<void> _submit() async {
    final price = _price;
    if (price == null || _busy) return;
    setState(() => _busy = true);
    final ok = await widget.onConfirm(price);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(price);
      return;
    }
    setState(() => _busy = false);
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final bool isUz = loc.ha.toLowerCase() == 'ha';
    final price = _price;

    return AlertDialog(
      elevation: 0,
      backgroundColor: Colors.transparent,
      // Past ekranli kassada (768 px va undan kam) raqam tugmalari sig'masa
      // oyna aylantiriladi, tugmalar kesilib qolmaydi.
      scrollable: true,
      content: Container(
        padding: const EdgeInsets.all(20),
        width: SizeConfig.h * 42,
        decoration: BoxDecoration(
          boxShadow: const [BoxShadow(color: Colors.red, blurRadius: 100)],
          color: MyThemes.darkBackgroundColor,
          borderRadius: BorderRadius.circular(SizeConfig.v * 1.1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              loc.narh_qoyilmagan,
              textAlign: TextAlign.center,
              style: MyThemes.txtStyle(
                color: MyThemes.textWhiteColor,
                fontSize: 2.6,
              ),
            ),
            SizedBox(height: SizeConfig.v * 1.5),
            Text(
              widget.productName,
              key: const Key('zero_price_product_name'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MyThemes.txtStyle(
                color: MyThemes.textWhiteColor,
                fontSize: 2.4,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: SizeConfig.v * 1.5),
            Text(
              widget.unitHint ??
                  (isUz ? 'Sotish narxini kiriting' : 'Введите цену продажи'),
              style: MyThemes.txtStyle(color: Colors.grey, fontSize: 2),
            ),
            SizedBox(height: SizeConfig.v * 0.8),
            TextField(
              key: const Key('zero_price_input'),
              controller: _controller,
              focusNode: _focusNode,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(ZeroPriceRules.maxDigits),
              ],
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
              decoration: InputDecoration(
                hintText: '0',
                hintStyle: const TextStyle(color: Colors.grey),
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                border: OutlineInputBorder(
                  borderSide: const BorderSide(color: Colors.grey, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: const BorderSide(color: Colors.grey, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: const BorderSide(color: Colors.white, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            SizedBox(height: SizeConfig.v * 0.6),
            Text(
              price == null
                  ? ' '
                  : "${MoneyFormatter.inputMoneyFormatter.format(price).replaceAll(',', ' ')} ${isUz ? "so'm" : 'сум'}",
              key: const Key('zero_price_preview'),
              style: MyThemes.txtStyle(color: Colors.grey, fontSize: 2.2),
            ),
            SizedBox(height: SizeConfig.v * 0.6),
            for (final row in const [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
              ['00', '0', '⌫'],
            ])
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final key in row)
                    LockNumberButton(
                      key: Key('zero_price_key_$key'),
                      number: key,
                      sizeEdited: true,
                      onPress: _busy
                          ? () {}
                          : key == '⌫'
                              ? _backspace
                              : () => _append(key),
                    ),
                ],
              ),
            SizedBox(height: SizeConfig.v * 1.2),
            Row(
              children: [
                Expanded(
                  child: DefaultButton(
                    key: const Key('zero_price_cancel'),
                    text: loc.bekor_qilish,
                    isButtonEnabled: !_busy,
                    deleteButton: true,
                    onPress: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DefaultButton(
                    key: const Key('zero_price_confirm'),
                    text: loc.qoshish,
                    isButtonEnabled: price != null && !_busy,
                    okButton: true,
                    onPress: _submit,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
