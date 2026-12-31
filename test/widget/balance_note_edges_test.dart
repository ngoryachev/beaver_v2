import 'package:beaver_v2/data/in_memory/in_memory_accounts_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_planned_ops_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_rates_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_scenarios_repository.dart';
import 'package:beaver_v2/data/in_memory/in_memory_settings_repository.dart';
import 'package:beaver_v2/domain/models/account.dart';
import 'package:beaver_v2/domain/models/scenario.dart';
import 'package:beaver_v2/domain/models/user_settings.dart';
import 'package:beaver_v2/presentation/providers/repo_providers.dart';
import 'package:beaver_v2/presentation/screens/home/balance_edit_sheet.dart';
import 'package:beaver_v2/presentation/screens/home/home_screen.dart';
import 'package:beaver_v2/presentation/screens/home/widgets/account_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Edges of the inline note that the main note tests do not walk: the sheet
/// opened from the home screen and closed mid-edit, a keypad tap while the
/// field is open, and the note next to «Не в сценарии» on the card.
const _userId = 'u1';

Account _account({String? note}) => Account(
  id: 'a1',
  userId: _userId,
  name: 'Петя',
  currencyCode: 'RUB',
  balance: 100000,
  note: note,
);

Future<InMemoryAccountsRepository> _pumpHome(
  WidgetTester tester,
  Account account,
) async {
  final repository = InMemoryAccountsRepository([account]);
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
      child: const MaterialApp(home: HomeScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Finder get _sheet => find.byType(BalanceEditSheet);
Finder get _noteField => find.byType(TextField);

Future<void> _openSheetAndNote(WidgetTester tester, String label) async {
  await tester.tap(find.text('Петя'));
  await tester.pumpAndSettle();
  expect(_sheet, findsOneWidget);
  await tester.tap(find.descendant(of: _sheet, matching: find.text(label)));
  await tester.pumpAndSettle();
  expect(_noteField, findsOneWidget);
}

String? _cardSubtitle(WidgetTester tester) {
  final tile = tester.widget<ListTile>(
    find.descendant(
      of: find.byType(AccountCard),
      matching: find.byType(ListTile),
    ),
  );
  return (tile.subtitle as Text?)?.data;
}

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  testWidgets('a note saved in the sheet shows up on the home card', (
    tester,
  ) async {
    final repository = await _pumpHome(tester, _account());
    expect(_cardSubtitle(tester), isNull);

    await _openSheetAndNote(tester, 'Комментарий');
    await tester.enterText(_noteField, 'должен 5000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_sheet, findsOneWidget);

    // Close the sheet the way a user does: tap the barrier above it.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(_sheet, findsNothing);
    expect(tester.takeException(), isNull);

    expect((await repository.getAll()).single.note, 'должен 5000');
    expect(_cardSubtitle(tester), 'должен 5000');
  });

  testWidgets('tapping the barrier while the field is open saves the note', (
    tester,
  ) async {
    final repository = await _pumpHome(tester, _account(note: 'старое'));

    await _openSheetAndNote(tester, 'старое');
    await tester.enterText(_noteField, 'новое');
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(_sheet, findsNothing);
    expect(tester.takeException(), isNull);
    expect((await repository.getAll()).single.note, 'новое');
    expect(_cardSubtitle(tester), 'новое');
  });

  testWidgets('closing the sheet with Back mid-edit does not throw', (
    tester,
  ) async {
    await _pumpHome(tester, _account(note: 'старое'));

    await _openSheetAndNote(tester, 'старое');
    await tester.enterText(_noteField, 'новое');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pumpAndSettle();

    expect(_sheet, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a keypad tap with the field open saves the note and counts', (
    tester,
  ) async {
    final repository = await _pumpHome(tester, _account());

    await _openSheetAndNote(tester, 'Комментарий');
    await tester.enterText(_noteField, 'Вася');
    await tester.tap(find.widgetWithText(OutlinedButton, '7'));
    await tester.pumpAndSettle();

    expect(_noteField, findsNothing);
    expect((await repository.getAll()).single.note, 'Вася');
    expect(find.textContaining('Станет'), findsOneWidget);

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    final stored = (await repository.getAll()).single;
    expect(stored.note, 'Вася');
    expect(stored.balance, 700);
    expect(_sheet, findsNothing);
    expect(_cardSubtitle(tester), 'Вася');
  });

  testWidgets('on the card the note comes after «Не в сценарии»', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AccountCard(
            account: _account(note: 'вернёт'),
            onTap: () {},
            baseAmount: 100000,
            baseCurrency: 'RUB',
            excluded: true,
          ),
        ),
      ),
    );
    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect((tile.subtitle as Text?)?.data, 'Не в сценарии · вернёт');
  });

  testWidgets('a 40-character note fits the card on one line', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await _pumpHome(tester, _account(note: 'Ш' * 40));
    expect(tester.takeException(), isNull);
    expect(_cardSubtitle(tester), 'Ш' * 40);
  });
}
