import 'package:beaver_v2/domain/models/account.dart';
import 'package:flutter_test/flutter_test.dart';

Account _account({String? note}) => Account(
  id: 'a1',
  userId: 'u1',
  name: 'Карта',
  currencyCode: 'RUB',
  note: note,
);

void main() {
  group('the constructor normalizes the note', () {
    test('no note is null', () => expect(_account().note, isNull));
    test('empty becomes null', () => expect(_account(note: '').note, isNull));
    test(
      'whitespace becomes null',
      () => expect(_account(note: '  \t ').note, isNull),
    );
    test('text is trimmed', () {
      expect(_account(note: '  Петя должен  ').note, 'Петя должен');
    });
  });

  group('copyWith', () {
    final withNote = _account(note: 'Петя');

    test('keeps the note when none is passed', () {
      expect(withNote.copyWith(balance: 5).note, 'Петя');
    });

    test('sets a new note, trimmed', () {
      expect(withNote.copyWith(note: ' Вася ').note, 'Вася');
      expect(_account().copyWith(note: 'Вася').note, 'Вася');
    });

    test('an empty or blank string clears it', () {
      expect(withNote.copyWith(note: '').note, isNull);
      expect(withNote.copyWith(note: '   ').note, isNull);
    });
  });

  group('equality includes the note', () {
    test('accounts differing only in the note are not equal', () {
      expect(_account(note: 'a'), isNot(_account(note: 'b')));
      expect(_account(note: 'a'), isNot(_account()));
    });

    test('equal notes, equal accounts and hash codes', () {
      expect(_account(note: 'a'), _account(note: ' a '));
      expect(_account(note: 'a').hashCode, _account(note: ' a ').hashCode);
      expect(_account(note: '').hashCode, _account().hashCode);
    });

    test('the hash code changes with the note', () {
      expect(_account(note: 'a').hashCode, isNot(_account().hashCode));
    });
  });
}
