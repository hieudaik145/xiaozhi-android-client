import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:timeago/timeago.dart' as timeago;

/// The current app has one complete UI language, Vietnamese.
/// Server replies and user-authored content keep their original language.
Future<void> initializeVietnameseFormatting() async {
  Intl.defaultLocale = 'vi';
  await initializeDateFormatting('vi');
  timeago.setLocaleMessages('vi', timeago.ViMessages());
  timeago.setDefaultLocale('vi');
}
