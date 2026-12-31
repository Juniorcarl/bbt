import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Changes the password after checking the current one, then signs out every
/// other device. Returns what went wrong in plain words, or null when done.
Future<String?> changePassword(GoTrueClient auth, String current, String next) async {
  final email = auth.currentUser?.email;
  if (email == null) return 'Sign in again first.';
  try {
    await auth.signInWithPassword(email: email, password: current);
  } on AuthException catch (e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login')) return 'Your current password is wrong.';
    if (m.contains('rate limit')) return 'Too many attempts. Wait a minute and try again.';
    return e.message;
  } catch (_) {
    return "Couldn't check your password. Check your connection.";
  }
  try {
    await auth.updateUser(UserAttributes(password: next, currentPassword: current));
  } on AuthException catch (e) {
    return e.message;
  } catch (_) {
    return "Couldn't change password. Check your connection.";
  }
  try {
    await auth.signOut(scope: SignOutScope.others);
  } catch (_) {} // the password itself has changed
  return null;
}

/// Why [next] can't be used, or null when it is fine.
String? newPasswordProblem(String current, String next) {
  if (next.length < 8 || !RegExp(r'[A-Za-z]').hasMatch(next) || !RegExp(r'\d').hasMatch(next)) {
    return 'Use at least 8 characters with both letters and numbers.';
  }
  if (next == current) return 'Choose a password you are not using now.';
  return null;
}

/// Asks for the current and the new password. Closes with true when changed.
class ChangePasswordDialog extends StatefulWidget {
  final Future<String?> Function(String current, String next) onChange;
  const ChangePasswordDialog({super.key, required this.onChange});

  @override
  State<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final problem = _current.text.isEmpty
        ? 'Enter your current password.'
        : newPasswordProblem(_current.text, _next.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onChange(_current.text, _next.text);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Change password'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: _current,
              autofocus: true,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Current password'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _next,
              obscureText: true,
              autofillHints: const [AutofillHints.newPassword],
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'New password'),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))
            else
              const Text('Use 8 or more characters, with letters and numbers. Your other devices will be signed out.'),
            const SizedBox(height: 8),
            const Text('Forgot it? Sign out, then tap "Forgot password?".'),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Changing…' : 'Change')),
        ],
      );
}
