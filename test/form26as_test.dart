import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:invest_tracker/core/dates.dart';
import 'package:invest_tracker/logic/ais_pdf.dart';
import 'package:invest_tracker/logic/form26as_parser.dart';
import 'package:invest_tracker/models/ais.dart';
import 'package:invest_tracker/models/member.dart';

import 'support/form26as_fixture.dart';

void main() {
  group('Form 26AS', () {
    void checkCore(List<AisRecord> records) {
      final salary = records.firstWhere((r) => r.code == 'TDS-192');
      expect(salary.part, 'I');
      expect(salary.source, 'ACME STEEL LIMITED');
      expect(salary.tan, 'MUMA12345B');
      expect(salary.isSalary, isTrue);
      expect(salary.entries, hasLength(2));
      expect(salary.total, 1440000);
      expect(salary.tdsDeducted, 96000);
      expect(salary.entries.first.date, DateTime(2026, 3, 31));
      expect(salary.entries.first.quarter, 'Q4(Jan-Mar)');
      expect(salary.entries.first.status, 'Final');

      // One bank, two sections: interest and cash withdrawal are separate.
      final interest = records.firstWhere((r) => r.code == 'TDS-194A');
      expect(interest.source, 'STATE BANK OF INDIA');
      expect(interest.isInterest, isTrue);
      expect(interest.total, 30000);
      expect(interest.tdsDeducted, 3000);
      final cash = records.firstWhere((r) => r.code == 'TDS-194N');
      expect(cash.isInterest, isFalse);
      expect(cash.description, startsWith('Cash withdrawal'));
    }

    test('reads the PDF (password = date of birth)', () {
      final r = readForm26as(
        buildForm26asFixturePdf(),
        password: form26asFixturePassword,
      );
      expect(r.kind, StatementKind.form26as);
      expect(r.looksLikeAis, isTrue);
      expect(r.year, const TaxYear(2025));
      checkCore(r.records);

      final g = r.records.firstWhere((x) => x.part == 'II');
      expect(g.source, 'CANARA BANK');
      expect(g.description, contains('15G/15H'));
      expect(g.tdsDeducted, 0);

      final tcs = r.records.firstWhere((x) => x.part == 'VI');
      expect(tcs.isTcs, isTrue);
      expect(tcs.code, 'TCS-206CO');
      expect(tcs.tdsDeducted, 25000);

      expect(r.payments.single.amount, 15000);
      expect(r.payments.single.label, 'Advance tax');
      expect(r.payments.single.date, DateTime(2025, 9, 14));
      expect(r.refunds.single.amount, 61480);
      expect(r.refunds.single.date, DateTime(2025, 10, 30));

      final st = r.toStatement('m1');
      expect(st.docId, 'm1_2025_26as');
      expect(st.label, 'Form 26AS');
      expect(st.totalTds, 96000 + 6000 + 0 + 25000);
      expect(AisStatement.fromMap(st.toMap()).toMap(), st.toMap());
      expect(AisStatement.fromMap(st.toMap()).kind, StatementKind.form26as);
    });

    test('reads an unprotected PDF without a password', () {
      final r = readForm26as(buildForm26asFixturePdf(password: ''));
      checkCore(r.records);
    });

    test('password errors', () {
      final bytes = buildForm26asFixturePdf();
      expect(
        () => readForm26as(bytes),
        throwsA(
          isA<AisPdfException>().having(
            (e) => e.error,
            'error',
            AisPdfError.needsPassword,
          ),
        ),
      );
      expect(
        () => readForm26as(bytes, password: '31121999'),
        throwsA(
          isA<AisPdfException>().having(
            (e) => e.error,
            'error',
            AisPdfError.wrongPassword,
          ),
        ),
      );
      expect(
        form26asErrorMessage(const AisPdfException(AisPdfError.wrongPassword)),
        contains('DDMMYYYY'),
      );
    });

    test('reads the TRACES text export', () {
      final r = readForm26as(
        Uint8List.fromList(utf8.encode(form26asFixtureText)),
        fileName: '26AS.txt',
      );
      expect(r.year, const TaxYear(2025));
      checkCore(r.records);
    });

    test('password from date of birth', () {
      expect(
        form26asPasswordFor(
          Member(id: 'm', name: 'A', dateOfBirth: DateTime(1960, 1, 1)),
        ),
        '01011960',
      );
      expect(form26asPasswordFor(const Member(id: 'm', name: 'A')), isNull);
    });

    test('section names, old and new Act', () {
      expect(describeSection('192'), startsWith('Salary'));
      expect(describeSection('392'), startsWith('Salary'));
      expect(describeSection('194A'), startsWith('Interest'));
      expect(
        describeSection('393', payer: 'HDFC BANK'),
        startsWith('Interest'),
      );
      expect(describeSection('393', payer: 'ACME LTD'), startsWith('TDS'));
      expect(describeSection('206C(1H)'), startsWith('TCS'));
    });

    test('label is Form 168 from tax year 2026-27', () {
      const st = AisStatement(
        memberId: 'm',
        year: TaxYear(2026),
        records: [],
        kind: StatementKind.form26as,
      );
      expect(st.label, 'Form 168');
      expect(st.docId, 'm_2026_26as');
    });
  });
}
