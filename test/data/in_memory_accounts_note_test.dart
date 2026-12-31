import 'package:beaver_v2/data/in_memory/in_memory_accounts_repository.dart';
import 'package:beaver_v2/domain/models/account.dart';
import 'package:flutter_test/flutter_test.dart';

Account _account(String id, {String? note, int balance = 0}) => Account(
  id: id,
  userId: 'u1',
  name: id,
  currencyCode: 'RUB',
  balance: balance,
  note: note,
);

void main() {
  test('save stores the note and getAll returns it', () async {
    final repository = InMemoryAccountsRepository();
    await repository.save(_account('a1', note: 'Петя должен 500'));

    expect((await repository.getAll()).single.note, 'Петя должен 500');
  });

  test('a second save updates and then clears the note', () async {
    final repository = InMemoryAccountsRepository([
      _account('a1', note: 'старое'),
    ]);
    final stored = (await repository.getAll()).single;

    await repository.save(stored.copyWith(note: 'новое'));
    expect((await repository.getAll()).single.note, 'новое');

    await repository.save(stored.copyWith(note: ''));
    expect((await repository.getAll()).single.note, isNull);
  });

  test('a transfer keeps the notes of both accounts', () async {
    final repository = InMemoryAccountsRepository([
      _account('a1', note: 'от', balance: 1000),
      _account('a2', note: 'к'),
    ]);

    await repository.transfer(
      fromAccountId: 'a1',
      toAccountId: 'a2',
      fromAmount: 400,
      toAmount: 400,
    );

    final byId = {for (final a in await repository.getAll()) a.id: a};
    expect(byId['a1']!.note, 'от');
    expect(byId['a1']!.balance, 600);
    expect(byId['a2']!.note, 'к');
    expect(byId['a2']!.balance, 400);
  });
}
