class AppConstants {
  // Full class name: debug and profile builds add an application ID suffix that the class does not have.
  static const widgetProviderClass = 'com.example.money_manager.MoneyWidgetProvider';

  static const String encryptionHeader = 'MM_ENC:';
  static const String transferNotePrefix = 'Transfer to target account ID: ';
  static const String creditCardPaymentNotePrefix = 'Credit Card payment to account ID: ';
  
  static const String defaultCurrency = 'USD';
  // One list for set-up and Settings, so a currency chosen in one is offered in the other.
  static const List<String> supportedCurrencies = [
    'USD', 'EUR', 'GBP', 'INR', 'JPY', 'AUD', 'CAD', 'CHF', 'CNY', 'HKD',
    'NZD', 'SEK', 'SGD', 'NOK', 'KRW', 'TRY', 'RUB', 'BRL', 'ZAR', 'MXN',
  ];
  static const String defaultTheme = 'dark';
  static const String defaultReminderTime = '20:00';
  
  // Storage keys for FlutterSecureStorage
  static const String securePinSaltKey = 'user_pin_salt';
  static const String secureSyncPasswordKey = 'sync_password';
  static const String secureSyncSaltKey = 'sync_salt';
  static const String secureSyncRoomCodeKey = 'sync_room_code';
  
  // Key derivation & encryption settings
  static const int pbkdf2Iterations = 100000;
  static const int pbkdf2KeyLength = 32; // 256 bits
  
  // Sync server defaults
  static const int syncRateLimitWindowMs = 60000; // 1 minute
  static const int syncRateLimitMaxRequests = 30;
}
