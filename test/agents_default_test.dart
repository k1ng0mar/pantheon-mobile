import 'package:flutter_test/flutter_test.dart';
import 'package:pantheon_mobile/models/config_doc.dart';

void main() {
  group('default agent detection', () {
    test('no [agents] table still lists Default, active', () {
      final doc = ConfigDoc(path: '', values: {}, raw: '');
      expect(doc.agentsWithDefault.keys, ['Default']);
      expect(doc.agentsWithDefault['Default']?['_default'], isTrue);
      expect(doc.effectiveActiveAgent, 'Default');
    });

    test('declaring agents does not make Default disappear', () {
      final doc = ConfigDoc(
          path: '',
          values: {
            'agents': {
              'nyx': {'display_name': 'Nyx'},
            },
          },
          raw: '');
      expect(doc.agentsWithDefault.keys, containsAll(['Default', 'nyx']));
      // No selector set: the runtime default still runs the work.
      expect(doc.effectiveActiveAgent, 'Default');
    });

    test('a declared default profile is not listed twice', () {
      final doc = ConfigDoc(
          path: '',
          values: {
            'agent': 'default',
            'agents': {
              'default': {'display_name': 'Mine'},
            },
          },
          raw: '');
      expect(doc.agentsWithDefault.keys, ['default']);
      expect(doc.agentsWithDefault['default']?['_default'], isNull);
      expect(doc.effectiveActiveAgent, 'default');
    });

    test('selector wins over the built-in default', () {
      final doc = ConfigDoc(
          path: '',
          values: {
            'agent': 'nyx',
            'agents': {
              'nyx': <String, dynamic>{},
            },
          },
          raw: '');
      expect(doc.effectiveActiveAgent, 'nyx');
    });
  });
}
