import 'dart:async';

import 'package:beaver_v2/data/in_memory/in_memory_accounts_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_planned_ops_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_rates_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_scenarios_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_settings_repository.dart';
import 'package:beaver_v2/domain/models/account.dart';
import 'package:beaver_v2/domain/models/scenario.dart';
import 'package:beaver_v2/domain/models/user_settings.dart';
import 'package:beaver_v2/presentation/format/code_point_limit_formatter.dart';
import 'package:beaver_v2/presentation/providers/repo_providers.dart';
import 'package:beaver_v2/presentation/screens/home/balance_edit_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// The sheet serialises its note and balance writes through one queue. These
/// cover the queue's failure paths and the sheet going away mid-write, plus the
/// code-point formatter's mid-text edits.
const _userId = 'u1';

/// Fails the first write, then behaves.
class _FlakyAccountsRepository extends InMemoryAccountsRepository {
  int failures = 1;
  int saves = 0;

  _FlakyAccountsRepository(super.seed);

  @override
  Future<void> save(Account account) async {
    saves++;
    if (failures > 0) {
      failures--;
      throw StateError('offline');
    }
    await super.save(account);
  }
}

/// Holds each write until released.
class _SlowAccountsRepository extends InMemoryAccountsRepository {
  final gates = <Completer<void>>[];

  _SlowAccountsRepository(super.seed);

  @override
  Future<void> save(Account account) async {
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    await super.save(account);
  }
}

Account _account({String? note}) => Account(
  id: 'a1',
  userId: _userId,
  name: 'Петя',
  currencyCode: 'RUB',
  balance: 100000,
  note: note,
);

/// The sheet sits behind a switch, so a test can take it away mid-write the
/// way closing the modal does, while the provider container lives on.
Future<void> _pump(
  WidgetTester tester,
  InMemoryAccountsRepository repository,
  Account account,
  ValueNotifier<bool> shown,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentUserIdProvider.overrideWithValue(_userId),
        accountsRepositoryProvider.overrideWithValue(repository),
        plannedOpsRepositoryProvider.overrideWithValue(
          InMemoryPlannedOpsRepository(),
        ),
        scenariosRepositoryProvider.overrideWithValue(
          InMemoryScenariosRepository([
            Scenario(id: 's1', userId: _userId, name: 'Все', isDefault: true),
          ]),
        ),
        ratesRepositoryProvider.overrideWithValue(InMemoryRatesRepository()),
        settingsRepositoryProvider.overrideWithValue(
          InMemorySettingsRepository(
            const UserSettings(userId: _userId, baseCurrency: 'RUB'),
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: shown,
            builder: (_, show, _) => show
                ? BalanceEditSheet(account: account)
                : const Text('closed'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<Account> _stored(InMemoryAccountsRepository repository) async =>
    (await repository.getAll()).single;

Finder get _noteField => find.byType(TextField);

Future<void> _editNote(WidgetTester tester, String from, String to) async {
  await tester.tap(find.text(from));
  await tester.pumpAndSettle();
  await tester.enterText(_noteField, to);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump();
}

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  testWidgets('a failed note write does not hold up or spoil a balance save', (
    tester,
  ) async {
    final account = _account(note: 'старое');
    final repository = _FlakyAccountsRepository([account]);
    await _pump(tester, repository, account, ValueNotifier(true));

    await _editNote(tester, 'старое', 'новое');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Не удалось сохранить комментарий'), findsOneWidget);
    // The line falls back to what is actually stored.
    expect(find.text('старое'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, '5'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    // Well inside the 6 s the failure SnackBar stays up.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final stored = await _stored(repository);
    expect(stored.balance, 500);
    expect(stored.note, 'старое');
    expect(repository.saves, 2);
    await tester.pumpAndSettle(const Duration(seconds: 7));
  });

  testWidgets('«Повторить» after a failed note write stores the note', (
    tester,
  ) async {
    final account = _account();
    final repository = _FlakyAccountsRepository([account]);
    await _pump(tester, repository, account, ValueNotifier(true));

    await _editNote(tester, 'Комментарий', 'вернуть 500');
    await tester.pump(const Duration(milliseconds: 500));
    expect((await _stored(repository)).note, isNull);

    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();

    expect((await _stored(repository)).note, 'вернуть 500');
    expect(find.text('вернуть 500'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a note write still lands when the sheet closes before it does', (
    tester,
  ) async {
    final account = _account();
    final repository = _SlowAccountsRepository([account]);
    final shown = ValueNotifier(true);
    await _pump(tester, repository, account, shown);

    await _editNote(tester, 'Комментарий', 'долг до пятницы');
    expect(repository.gates, hasLength(1));

    shown.value = false;
    await tester.pump();
    expect(find.text('closed'), findsOneWidget);

    repository.gates.single.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect((await _stored(repository)).note, 'долг до пятницы');
  });

  testWidgets('two quick note edits land in order, the last one wins', (
    tester,
  ) async {
    final account = _account(note: 'a');
    final repository = _SlowAccountsRepository([account]);
    await _pump(tester, repository, account, ValueNotifier(true));

    await _editNote(tester, 'a', 'b');
    await _editNote(tester, 'b', 'c');
    // The second waits for the first, so only one write is out.
    expect(repository.gates, hasLength(1));
    expect(find.text('c'), findsOneWidget);

    for (var i = 0; i < 10; i++) {
      for (final gate in repository.gates) {
        if (!gate.isCompleted) gate.complete();
      }
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();

    expect(repository.gates, hasLength(2));
    expect((await _stored(repository)).note, 'c');
    expect(find.text('c'), findsOneWidget);
  });

  group('CodePointLengthLimitingFormatter, edits inside the text', () {
    const formatter = CodePointLengthLimitingFormatter(40);
    const family = '\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}';

    TextEditingValue at(String text, int offset) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );

    test('a paste in the middle keeps the tail and trims the paste', () {
      final old = at('a' * 30, 10);
      final pasted = at('${'a' * 10}${'y' * 15}${'a' * 20}', 25);

      final result = formatter.formatEditUpdate(old, pasted);
      expect(result.text, '${'a' * 10}${'y' * 10}${'a' * 20}');
      expect(result.text.runes.length, 40);
      expect(result.selection.baseOffset, 20);
    });

    test('an emoji that does not fit whole is not split', () {
      final old = at('x' * 38, 38);
      final next = at('${'x' * 38}$family', 38 + family.length);

      final result = formatter.formatEditUpdate(old, next);
      expect(result.text, 'x' * 38);
      expect(result.selection.baseOffset, 38);
    });

    test('the cursor lands in UTF-16 units after surrogate pairs', () {
      final smile = '\u{1F600}';
      final old = at(smile * 39, smile.length * 39);
      final next = at('${smile * 39}ab', smile.length * 39 + 2);

      final result = formatter.formatEditUpdate(old, next);
      expect(result.text, '${smile * 39}a');
      expect(result.text.runes.length, 40);
      expect(result.selection.baseOffset, smile.length * 39 + 1);
    });

    test('replacing the whole full text with a long paste keeps its start', () {
      final old = TextEditingValue(
        text: 'x' * 40,
        selection: const TextSelection(baseOffset: 0, extentOffset: 40),
      );
      final next = at('y' * 50, 50);

      final result = formatter.formatEditUpdate(old, next);
      expect(result.text, 'y' * 40);
      expect(result.selection.baseOffset, 40);
    });
  });
}
