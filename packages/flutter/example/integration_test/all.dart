// Workaround for https://github.com/flutter/flutter/issues/101031
import 'integration_test.dart' as a;
import 'installation_id_test.dart' as installation_id;
import 'replay_test.dart' as b;
import 'platform_integrations_test.dart' as c;
import 'native_jni_utils_test.dart' as d;
import 'native_sdk_lifecycle_test.dart' as e;
import 'worker_exit_gate_test.dart' as worker_exit_gate;
import 'replay_config_test.dart' as f;
import 'cocoa_replay_test.dart' as g;
import 'android_replay_network_details_test.dart' as h;
import 'replay_network_details_leak_test.dart' as i;
import 'android_before_send_replay_test.dart' as j;
import 'webview_plugin_test.dart' as webview;

void main() {
  a.main();
  installation_id.main();
  b.main();
  c.main();
  d.main();
  e.main();
  worker_exit_gate.main();
  f.main();
  g.main();
  h.main();
  i.main();
  j.main();
  webview.main();
}
