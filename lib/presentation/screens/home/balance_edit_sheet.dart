import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/account.dart';
import '../../../domain/models/currency.dart';
import '../../../domain/models/money.dart';
import '../../format/code_point_limit_formatter.dart';
import '../../format/money_format.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/write_guard.dart';
import 'widgets/amount_keypad.dart';

/// Edits one account's balance, and its optional short note.
///
/// Three modes, because that is how the balance is actually corrected in
/// practice: «=» types the new balance outright, «+» and «−» adjust the current
/// one — no mental arithmetic needed to record «spent 250».
///
/// The note sits under the account name as one quiet line and turns into a
/// field when tapped. It saves on its own, on Enter or when the field loses
/// focus, and never closes the sheet.
class BalanceEditSheet extends ConsumerStatefulWidget {
  final Account account;

  const BalanceEditSheet({super.key, required this.account});

  static Future<void> show(BuildContext context, Account account) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => BalanceEditSheet(account: account),
    );
  }

  @override
  ConsumerState<BalanceEditSheet> createState() => _BalanceEditSheetState();
}

class _BalanceEditSheetState extends ConsumerState<BalanceEditSheet> {
  KeypadMode _mode = KeypadMode.set;
  String _input = '';
  bool _saving = false;

  bool _editingNote = false;
  final _noteController = TextEditingController();
  final _noteFocus = FocusNode();

  /// Tail of this sheet's account writes (notes and the balance), errors
  /// swallowed. Each write starts only after the previous one has finished
  /// and refetched, and builds on the account that one produced, so no upsert
  /// can land out of order and roll back another's field.
  Future<void> _writes = Future.value();

  /// The note last committed while its write is still in flight. Writes are
  /// pessimistic, so without this the line would fall back to the old note for
  /// the whole round trip and a reopened field would be prefilled with it.
  bool _notePending = false;
  String? _pendingNote;

  /// Bumped on each note commit, so only the latest one clears [_notePending].
  int _noteCommits = 0;

  String? get _shownNote => _notePending ? _pendingNote : _account.note;

  /// The account as the provider has it now, so a saved note shows up at once
  /// and a balance save that follows it does not write the stale note back.
  /// Falls back to [BalanceEditSheet.account] while the list is loading.
  Account get _account => _fresh(ref.read(accountsProvider).valueOrNull);

  Account _fresh(List<Account>? accounts) {
    if (accounts != null) {
      for (final account in accounts) {
        if (account.id == widget.account.id) return account;
      }
    }
    return widget.account;
  }

  @override
  void initState() {
    super.initState();
    _noteFocus.addListener(() {
      if (!_noteFocus.hasFocus) _commitNote();
    });
  }

  @override
  void dispose() {
    _noteController.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  /// Queues [write] behind every earlier write of this sheet and hands it the
  /// account as it is once those have landed. Read through the container, not
  /// `ref`, so a write queued just before the sheet closes still finds it.
  Future<void> _enqueue(
    Future<void> Function(AccountsNotifier notifier, Account fresh) write,
  ) {
    final container = ProviderScope.containerOf(context, listen: false);
    final next = _writes.then(
      (_) => write(
        container.read(accountsProvider.notifier),
        _fresh(container.read(accountsProvider).valueOrNull),
      ),
    );
    _writes = next.then((_) {}, onError: (_) {});
    return next;
  }

  void _startNoteEdit() {
    final note = _shownNote ?? '';
    _noteController.value = TextEditingValue(
      text: note,
      selection: TextSelection.collapsed(offset: note.length),
    );
    setState(() => _editingNote = true);
  }

  /// Leaves edit mode and writes the note if it actually changed. Runs from
  /// both Enter and focus loss, so the first call wins and the rest are no-ops.
  void _commitNote() {
    if (!_editingNote || !mounted) return;
    final note = Account.normalizeNote(_noteController.text);
    if (note == _shownNote) {
      setState(() => _editingNote = false);
      return;
    }
    final commit = ++_noteCommits;
    setState(() {
      _editingNote = false;
      _notePending = true;
      _pendingNote = note;
    });
    runWrite(context, () {
      final write = _enqueue(
        (notifier, fresh) => notifier.setNote(fresh, note),
      );
      // Settle the line as soon as the write itself does — on failure too, so
      // it does not keep showing an unsaved note behind the SnackBar.
      write.then(
        (_) => _settleNote(commit),
        onError: (_) => _settleNote(commit),
      );
      return write;
    }, failureMessage: 'Не удалось сохранить комментарий');
  }

  void _settleNote(int commit) {
    if (!mounted || commit != _noteCommits) return;
    setState(() => _notePending = false);
  }

  int get _decimals => Currency.decimalsOf(_account.currencyCode);

  /// The typed number in minor units, or `null` when nothing usable was typed.
  int? get _typedMinor => _input.isEmpty
      ? null
      : Money.tryParse(_input, decimals: _decimals)?.minor;

  /// Balance the account would end up with.
  int get _resultBalance {
    final typed = _typedMinor;
    if (typed == null) return _account.balance;
    return switch (_mode) {
      KeypadMode.set => typed,
      KeypadMode.add => _account.balance + typed,
      KeypadMode.subtract => _account.balance - typed,
    };
  }

  void _digit(String digit) {
    setState(() {
      if (digit == ',') {
        if (_input.contains(',')) return;
        _input = _input.isEmpty ? '0,' : '$_input,';
        return;
      }
      // Cap the fractional part at the currency's precision, so typing does not
      // silently produce a value that gets rounded on save.
      final separator = _input.indexOf(',');
      if (separator >= 0 && _input.length - separator - 1 >= _decimals) return;
      if (_input == '0') {
        _input = digit;
        return;
      }
      _input += digit;
    });
  }

  void _backspace() {
    setState(() {
      if (_input.isNotEmpty) {
        _input = _input.substring(0, _input.length - 1);
      }
    });
  }

  Future<void> _save() async {
    if (_typedMinor == null) return;
    setState(() => _saving = true);
    // The target is taken before the note settles: it is what the user saw
    // under «Станет», and a note write leaves the balance alone.
    final target = _resultBalance;
    _commitNote();
    // Queued behind any note write, so it carries the note that write stored.
    final ok = await runWrite(
      context,
      () => _enqueue((notifier, fresh) => notifier.setBalance(fresh, target)),
      failureMessage: 'Не удалось изменить баланс',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typed = _typedMinor;
    // Watched so the note line follows a save; the getter reads the same value.
    ref.watch(accountsProvider);

    // Scrolls only when it has to: a short screen, or the keyboard the note
    // field brings up on top of the keypad. Otherwise it sizes to its content
    // and the sheet drags exactly as before.
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: 16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_account.name, style: theme.textTheme.titleLarge),
            _editingNote ? _noteField(theme) : _noteLine(theme),
            const SizedBox(height: 4),
            Text(
              'Сейчас ${formatMoney(_account.balance, _account.currencyCode)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Text(_mode.label, style: theme.textTheme.headlineSmall),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _input.isEmpty ? '0' : _input,
                      textAlign: TextAlign.right,
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    Currency.byCode(_account.currencyCode).symbol,
                    style: theme.textTheme.titleMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              typed == null
                  ? 'Введите сумму'
                  : 'Станет ${formatMoney(_resultBalance, _account.currencyCode)}',
              textAlign: TextAlign.right,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            AmountKeypad(
              onDigit: _digit,
              onBackspace: _backspace,
              mode: _mode,
              onModeChanged: (mode) => setState(() => _mode = mode),
              allowDecimal: _decimals > 0,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: typed == null || _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
  }

  /// The note, or a faint «Комментарий» hint when there is none. Tapping
  /// either opens the field.
  Widget _noteLine(ThemeData theme) {
    final note = _shownNote;
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: _startNoteEdit,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            note ?? 'Комментарий',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: note == null
                ? theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  )
                : theme.textTheme.bodyMedium,
          ),
        ),
      ),
    );
  }

  Widget _noteField(ThemeData theme) {
    return TextField(
      controller: _noteController,
      focusNode: _noteFocus,
      autofocus: true,
      maxLines: 1,
      // maxLength counts graphemes; the formatter adds the code-point cap the
      // database CHECK actually enforces.
      maxLength: Account.noteMaxLength,
      maxLengthEnforcement: MaxLengthEnforcement.enforced,
      inputFormatters: const [
        CodePointLengthLimitingFormatter(Account.noteMaxLength),
      ],
      buildCounter:
          (_, {required currentLength, required isFocused, maxLength}) => null,
      textInputAction: TextInputAction.done,
      textCapitalization: TextCapitalization.sentences,
      style: theme.textTheme.bodyMedium,
      decoration: const InputDecoration(
        isDense: true,
        hintText: 'Комментарий',
        contentPadding: EdgeInsets.symmetric(vertical: 6),
      ),
      onSubmitted: (_) => _commitNote(),
      onTapOutside: (_) => _noteFocus.unfocus(),
    );
  }
}
