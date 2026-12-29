import 'package:moneyfy/components/formatters/number_format.dart';

// Legacy snapshots and older clients used 1 for an unknown USD/KRW rate.
bool isUsableUsdKrwRate(double? rate) =>
    rate != null && rate.isFinite && rate > 1;

class MissingExchangeRate implements Exception {
  const MissingExchangeRate();

  @override
  String toString() => '환율 미확인 · 환율을 업데이트하면 원화 금액을 확인할 수 있어요.';
}

double amountInKrw(double amount, String currencyCode, double? rate) {
  if (amount == 0 || currencyCode.toUpperCase() != 'USD') return amount;
  if (!isUsableUsdKrwRate(rate)) throw const MissingExchangeRate();
  return amount * rate!;
}

enum MoneyfyDisplayCurrency { krw, usd }

class MoneyfyDisplayCurrencySettings {
  static MoneyfyDisplayCurrency current = MoneyfyDisplayCurrency.krw;
  static double? usdKrwRate;

  static void update({MoneyfyDisplayCurrency? currency, double? rate}) {
    current = MoneyfyDisplayCurrency.krw;
    usdKrwRate = isUsableUsdKrwRate(rate) ? rate : null;
  }

  static String get code => 'KRW';

  static double convertFromKrw(double amountKrw) => amountKrw;

  static String formatAmountFromKrw(double amountKrw) {
    return _formatAmount(amountKrw, currency: MoneyfyDisplayCurrency.krw);
  }

  static String formatSignedAmountFromKrw(double amountKrw) {
    final prefix = amountKrw > 0
        ? '+'
        : amountKrw < 0
        ? '-'
        : '';
    return '$prefix${_formatAmount(amountKrw.abs(), currency: MoneyfyDisplayCurrency.krw)}';
  }

  static String formatAmountFromSource(
    double amount, {
    required String sourceCurrency,
    double? exchangeRate,
  }) {
    final normalizedSource = sourceCurrency.toUpperCase();
    if (normalizedSource == 'USD') {
      return _formatAmount(amount, currency: MoneyfyDisplayCurrency.usd);
    }
    return _formatAmount(amount, currency: MoneyfyDisplayCurrency.krw);
  }

  static String _formatAmount(
    double amount, {
    required MoneyfyDisplayCurrency currency,
  }) {
    final isNegative = amount < 0;
    final absolute = amount.abs();
    final isDollar = currency == MoneyfyDisplayCurrency.usd;
    final symbol = isDollar ? r'$' : '₩';
    final cents = isDollar && !absolute.toStringAsFixed(2).endsWith('.00');
    final formatted = formatCurrency(absolute, fractionDigits: cents ? 2 : 0);
    return "${isNegative ? '-' : ''}$symbol$formatted";
  }
}
