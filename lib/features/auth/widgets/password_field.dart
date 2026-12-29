import 'package:flutter/material.dart';

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.newPassword = false,
    this.confirmation = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool newPassword;
  final bool confirmation;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.confirmation ? '비밀번호 확인' : '비밀번호';
    return TextField(
      controller: widget.controller,
      autofillHints: [
        widget.newPassword ? AutofillHints.newPassword : AutofillHints.password,
      ],
      autocorrect: false,
      enableSuggestions: false,
      obscureText: !_visible,
      textInputAction: widget.onSubmitted == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: label,
        hintText: widget.confirmation ? '비밀번호를 다시 입력하세요' : '비밀번호를 입력하세요',
        suffixIcon: IconButton(
          tooltip: _visible ? '$label 숨기기' : '$label 표시',
          onPressed: () => setState(() => _visible = !_visible),
          icon: Icon(
            _visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
        ),
      ),
    );
  }
}
