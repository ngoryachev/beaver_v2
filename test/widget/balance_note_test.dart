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
import 'package:beaver_v2/presentation/screens/home/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// The note is edited inline in the balance sheet. These drive that line —
/// add, edit, erase — and check the two writes (note, balance) do not undo each
/// other.
const _userId = 'u1';

/// One grapheme, five code points: what `TextField.maxLength` and Postgres
/// `char_length` disagree about.
const _family = '\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}';

/// Counts writes, so a test can tell «saved the same note again» from «did not
/// write at all».
class _CountingAccountsRepository extends InMemoryAccountsRepository {
  int saves = 0;

  _CountingAccountsRepository(super.seed);

  @override
  Future<void> save(Account account) {
    saves++;
    return super.save(account);
  }
}

/// Refuses every write, as a dropped connection or a CHECK violation would.
class _FailingAccountsRepository extends _CountingAccountsRepository {
  _FailingAccountsRepository(super.seed);

  @override
  Future<void> save(Account account) async {
    saves++;
    throw StateError('offline');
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

Future<_CountingAccountsRepository> _pumpSheet(
  WidgetTester tester,
  Account account, {
  _CountingAccountsRepository? repo,
}) async {
  final repository = repo ?? _CountingAccountsRepository([account]);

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
        home: Scaffold(body: BalanceEditSheet(account: account)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<Account> _stored(InMemoryAccountsRepository repository) async =>
    (await repository.getAll()).single;

Finder get _noteField => find.byType(TextField);

Future<void> _openNote(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  expect(_noteField, findsOneWidget);
}

Future<void> _submit(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _tapKeys(WidgetTester tester, List<String> keys) async {
  for (final key in keys) {
    await tester.tap(find.widgetWithText(OutlinedButton, key));
    await tester.pump();
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  testWidgets('without a note the sheet shows only a quiet hint', (
    tester,
  ) async {
    await _pumpSheet(tester, _account());

    expect(find.text('Комментарий'), findsOneWidget);
    expect(_noteField, findsNothing);
  });

  testWidgets('a note is added through the hint and the sheet stays open', (
    tester,
  ) async {
    final repository = await _pumpSheet(tester, _account());

    await _openNote(tester, 'Комментарий');
    await tester.enterText(_noteField, '  должен 5000  ');
    await _submit(tester);

    expect((await _stored(repository)).note, 'должен 5000');
    expect(find.byType(BalanceEditSheet), findsOneWidget);
    expect(_noteField, findsNothing);
    expect(find.text('должен 5000'), findsOneWidget);
    expect(find.text('Комментарий'), findsNothing);
  });

  testWidgets('an existing note is prefilled and can be edited', (
    tester,
  ) async {
    final repository = await _pumpSheet(tester, _account(note: 'старое'));

    await _openNote(tester, 'старое');
    expect(tester.widget<TextField>(_noteField).controller!.text, 'старое');
    await tester.enterText(_noteField, 'новое');
    await _submit(tester);

    expect((await _stored(repository)).note, 'новое');
    expect(find.text('новое'), findsOneWidget);
  });

  testWidgets('clearing the field erases the note', (tester) async {
    final repository = await _pumpSheet(tester, _account(note: 'старое'));

    await _openNote(tester, 'старое');
    await tester.enterText(_noteField, '   ');
    await _submit(tester);

    expect((await _stored(repository)).note, isNull);
    expect(find.text('Комментарий'), findsOneWidget);
    expect(find.text('старое'), findsNothing);
  });

  testWidgets('submitting the unchanged note does not write', (tester) async {
    final repository = await _pumpSheet(tester, _account(note: 'старое'));

    await _openNote(tester, 'старое');
    await tester.enterText(_noteField, ' старое ');
    await _submit(tester);

    expect(repository.saves, 0);
    expect(find.text('старое'), findsOneWidget);
  });

  testWidgets('a failed note write says so and keeps the sheet open', (
    tester,
  ) async {
    final account = _account(note: 'старое');
    final repository = await _pumpSheet(
      tester,
      account,
      repo: _FailingAccountsRepository([account]),
    );

    await _openNote(tester, 'старое');
    await tester.enterText(_noteField, 'новое');
    await _submit(tester);

    expect(repository.saves, 1);
    expect(find.text('Не удалось сохранить комментарий'), findsOneWidget);
    expect(find.byType(BalanceEditSheet), findsOneWidget);
    expect((await _stored(repository)).note, 'старое');
    expect(find.text('старое'), findsOneWidget);

    // Let the SnackBar time out so no timer outlives the test.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  testWidgets('a tap elsewhere saves the note', (tester) async {
    final repository = await _pumpSheet(tester, _account());

    await _openNote(tester, 'Комментарий');
    await tester.enterText(_noteField, 'Петя');
    await _tapKeys(tester, ['5']);
    await tester.pumpAndSettle();

    expect((await _stored(repository)).note, 'Петя');
    expect(_noteField, findsNothing);
    // The keypad still took the digit.
    expect(find.text('Введите сумму'), findsNothing);
  });

  testWidgets('a balance save after a note change keeps the new note', (
    tester,
  ) async {
    final repository = await _pumpSheet(tester, _account(note: 'старое'));

    await _openNote(tester, 'старое');
    await tester.enterText(_noteField, 'новое');
    await _submit(tester);
    await _tapKeys(tester, ['5', '0', '0']);
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();

    final stored = await _stored(repository);
    expect(stored.balance, 50000);
    expect(stored.note, 'новое');
  });

  testWidgets('«Сохранить» while the note is still open saves both', (
    tester,
  ) async {
    final repository = await _pumpSheet(tester, _account());

    await _tapKeys(tester, ['7']);
    await _openNote(tester, 'Комментарий');
    await tester.enterText(_noteField, 'Петя');
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();

    final stored = await _stored(repository);
    expect(stored.balance, 700);
    expect(stored.note, 'Петя');
  });

  testWidgets('the open note field fits the real sheet on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserIdProvider.overrideWithValue(_userId),
          accountsRepositoryProvider.overrideWithValue(
            InMemoryAccountsRepository([_account(note: 'x' * 40)]),
          ),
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
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // The card shows the note too; the sheet opens from the account name.
    await tester.tap(find.text('Петя'));
    await tester.pumpAndSettle();
    expect(find.byType(BalanceEditSheet), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.descendant(
        of: find.byType(BalanceEditSheet),
        matching: find.text('x' * 40),
      ),
    );
    await tester.pumpAndSettle();
    expect(_noteField, findsOneWidget);
    expect(tester.takeException(), isNull);

    // The keyboard the field brings up must not push the keypad out of the
    // sheet either.
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_noteField, findsOneWidget);
  });

  group('the 40-character limit counts code points, like the database', () {
    testWidgets('40 plain characters are accepted', (tester) async {
      final repository = await _pumpSheet(tester, _account());

      await _openNote(tester, 'Комментарий');
      await tester.enterText(_noteField, 'x' * 40);
      await _submit(tester);

      expect((await _stored(repository)).note, 'x' * 40);
    });

    testWidgets('40 code points with an emoji are accepted', (tester) async {
      final repository = await _pumpSheet(tester, _account());
      final note = '${'x' * 35}$_family';
      expect(note.runes.length, 40);

      await _openNote(tester, 'Комментарий');
      await tester.enterText(_noteField, note);
      await _submit(tester);

      expect((await _stored(repository)).note, note);
    });

    testWidgets('an emoji past 40 code points is not accepted', (tester) async {
      final repository = await _pumpSheet(tester, _account());
      // 37 graphemes, so maxLength alone would let it through; 41 code points,
      // so the database CHECK would reject it.
      final note = '${'x' * 36}$_family';

      await _openNote(tester, 'Комментарий');
      await tester.enterText(_noteField, note);
      final typed = tester.widget<TextField>(_noteField).controller!.text;
      expect(typed.runes.length, lessThanOrEqualTo(40));
      expect(typed, 'x' * 36);
      await _submit(tester);

      final stored = (await _stored(repository)).note!;
      expect(stored.runes.length, lessThanOrEqualTo(40));
    });
  });

  group('CodePointLengthLimitingFormatter', () {
    const formatter = CodePointLengthLimitingFormatter(40);
    TextEditingValue value(String text) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );

    test('lets through text within the limit', () {
      final next = value('${'x' * 35}$_family');
      expect(formatter.formatEditUpdate(value(''), next), next);
    });

    test('cuts a paste between graphemes, never inside an emoji', () {
      final result = formatter.formatEditUpdate(
        value(''),
        value('${'x' * 38}$_family'),
      );
      expect(result.text, 'x' * 38);
      expect(result.selection.baseOffset, 38);
    });

    test('refuses an insertion into a full field', () {
      final full = value('x' * 40);
      expect(formatter.formatEditUpdate(full, value('${'x' * 40}y')), full);
    });
  });
}
