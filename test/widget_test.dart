import 'package:mapabuses/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BusStop se guarda y se lee igual', () {
    const s = BusStop(id: '72', name: 'Cibeles', lines: ['1', '74']);
    final back = BusStop.fromJson(s.toJson());
    expect(back.id, '72');
    expect(back.name, 'Cibeles');
    expect(back.lines, ['1', '74']);
  });

  test('999999 segundos significa más de 20 minutos', () {
    const a = Arrival(line: '27', destination: 'Plaza Castilla', seconds: 999999, busId: '1');
    expect(a.isFar, isTrue);
  });
}
