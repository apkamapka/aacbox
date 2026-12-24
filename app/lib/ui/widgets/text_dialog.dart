import 'package:flutter/material.dart';

import '../l10n.dart';

/// Okno z jednym polem tekstowym. null = anulowano.
/// [secret] – hasło: ukryte znaki, a spacje na brzegach zostają.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required int maxLength,
  String initial = '',
  String? label,
  String? hint,
  bool secret = false,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: title,
        confirmLabel: confirmLabel,
        maxLength: maxLength,
        initial: initial,
        label: label,
        hint: hint,
        secret: secret,
      ),
    );

class _TextDialog extends StatefulWidget {
  final String title;
  final String confirmLabel;
  final int maxLength;
  final String initial;
  final String? label;
  final String? hint;
  final bool secret;

  const _TextDialog({
    required this.title,
    required this.confirmLabel,
    required this.maxLength,
    required this.initial,
    required this.label,
    required this.hint,
    required this.secret,
  });

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  late bool _hidden = widget.secret;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, widget.secret ? _controller.text : _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: _hidden,
        autocorrect: !widget.secret,
        enableSuggestions: !widget.secret,
        maxLength: widget.maxLength,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          counterText: '',
          suffixIcon: widget.secret
              ? IconButton(
                  icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                  onPressed: () => setState(() => _hidden = !_hidden),
                )
              : null,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
