import 'dart:ui' show PlatformDispatcher;

import 'package:phone_numbers_parser/phone_numbers_parser.dart';

/// Country of the phone's region, used to read local phone numbers.
IsoCode? deviceIsoCountry() {
  final code = PlatformDispatcher.instance.locale.countryCode;
  if (code == null || code.trim().isEmpty) return null;
  return IsoCode.values.asNameMap()[code.trim().toUpperCase()];
}
