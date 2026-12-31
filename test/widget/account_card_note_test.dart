import 'package:beaver_v2/domain/models/account.dart';
import 'package:beaver_v2/presentation/format/money_format.dart';
import 'package:beaver_v2/presentation/screens/home/widgets/account_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

Account _account({String currencyCode = 'RUB', String? note}) => Account(
  id: 'a1',
  userId: 'u1',
  name: 'Долг Пети',
  currencyCode: currencyCode,
  balance: 50000,
  note: note,
);

Future<ListTile> _pumpCard(
  WidgetTester tester,
  Account account, {
  int? baseAmount,
  bool excluded = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AccountCard(
          account: account,
          onTap: () {},
          baseAmount: baseAmount,
          baseCurrency: 'RUB',
          excluded: excluded,
        ),
      ),
    ),
  );
  return tester.widget<ListTile>(find.byType(ListTile));
}

String? _subtitle(ListTile tile) => (tile.subtitle as Text?)?.data;

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  testWidgets('a base-currency account shows just the note', (tester) async {
    final tile = await _pumpCard(tester, _account(note: 'вернёт в мае'));

    expect(_subtitle(tile), 'вернёт в мае');
    final text = tile.subtitle! as Text;
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('a foreign account puts the note after the conversion', (
    tester,
  ) async {
    final tile = await _pumpCard(
      tester,
      _account(currencyCode: 'USD', note: 'Петя'),
      baseAmount: 4500000,
    );

    expect(_subtitle(tile), '≈ ${formatMoney(4500000, 'RUB')} · Петя');
  });

  testWidgets('the note comes after «Не в сценарии»', (tester) async {
    final tile = await _pumpCard(
      tester,
      _account(note: 'Петя'),
      excluded: true,
    );

    expect(_subtitle(tile), 'Не в сценарии · Петя');
  });

  testWidgets('without a note a base-currency account has no subtitle', (
    tester,
  ) async {
    final tile = await _pumpCard(tester, _account());

    expect(tile.subtitle, isNull);
  });

  testWidgets('without a note a foreign account keeps its old subtitle', (
    tester,
  ) async {
    final tile = await _pumpCard(
      tester,
      _account(currencyCode: 'USD'),
      baseAmount: 4500000,
    );

    expect(_subtitle(tile), '≈ ${formatMoney(4500000, 'RUB')}');
  });
}
