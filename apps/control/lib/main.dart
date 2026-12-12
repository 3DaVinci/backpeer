import 'package:backpeer_control/src/app.dart';
import 'package:backpeer_control/src/state/control_controller.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ControlApp(controller: ControlController.bootstrap()));
}
