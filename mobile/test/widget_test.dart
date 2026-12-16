import 'package:flutter_test/flutter_test.dart';

import 'package:copd_mobile_app/main.dart';

void main() {
  test('API_BASE_URL là URL http(s) hợp lệ', () {
    final uri = Uri.parse(apiBaseUrl);
    expect(uri.hasScheme, isTrue);
    expect(['http', 'https'], contains(uri.scheme));
    expect(uri.host, isNotEmpty);
  });
}
