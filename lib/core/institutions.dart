/// Names offered as one-tap choices in forms. Users can always type another.
class Institutions {
  const Institutions._();

  /// Insurers whose pension / annuity plans are most common.
  static const insurers = ['LIC', 'SBI Life', 'ICICI Prudential Life'];

  /// Well-known pension / annuity plans of each insurer (examples only).
  static const pensionPlans = <String, List<String>>{
    'LIC': ['Jeevan Akshay VII', 'New Jeevan Shanti', 'Smart Pension'],
    'SBI Life': ['Smart Annuity Plus', 'Saral Pension', 'Retire Smart Plus'],
    'ICICI Prudential Life': [
      'Guaranteed Pension Plan',
      'Guaranteed Pension Plan Flexi',
    ],
  };

  /// Stock brokers, for trading / demat accounts.
  static const brokers = [
    'Motilal Oswal',
    'Zerodha',
    'Groww',
    'Upstox',
    'Angel One',
    'ICICI Direct',
    'HDFC Securities',
    'Kotak Securities',
  ];
}
