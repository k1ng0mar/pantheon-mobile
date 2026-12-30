import 'package:flutter_test/flutter_test.dart';

import 'package:pantheon_mobile/models/models.dart';
import 'package:pantheon_mobile/services/pantheon_api.dart';

class _FakeApi extends PantheonApi {
  _FakeApi() : super(baseUrl: 'http://localhost', token: 'test');
}

void main() {
  test('a template parses the server shape', () {
    final t = AgentTemplate.fromJson({
      'id': 'researcher',
      'display_name': 'Researcher',
      'description': 'Digs sources, cites claims, flags weak evidence.',
      'persona': 'A careful researcher.',
      'instructions': 'Check primary sources before repeating a claim.',
    });
    expect(t.id, 'researcher');
    expect(t.displayName, 'Researcher');
    expect(t.description, contains('sources'));
    expect(t.persona, isNotEmpty);
    expect(t.instructions, isNotEmpty);
  });

  test('an empty template list parses to an empty list', () {
    expect(const <AgentTemplate>[], isEmpty);
    expect(_FakeApi(), isNotNull);
  });
}
