// Saving a key again on the device that already had it. When another device
// had removed it from the Orvix account meanwhile, the app said "synced" but
// uploaded nothing, so the key never came back to the other devices.

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:orvix/services/torbox_service.dart';

import '../support/real_wiring.dart';

const _geminiKey = 'made-up-gemini-key-0001';
const _torboxKey = 'made-up-torbox-key';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late TestDevice phone;
  late TestDevice tv;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet);
    phone = TestDevice.phone();
    tv = TestDevice.tv();
    await tv.start();
    await tv.signIn();
    await phone.start();
    await phone.signIn();
  });

  test('a Gemini key the TV removed is uploaded when it is saved again',
      () async {
    Future<void> saveOnPhone() async {
      await phone.start();
      await AiTranslationCredentialsService.setGeminiApiKey(_geminiKey);
      expect(await OrvixAccountService.aiTranslationKeySaved(),
          ProviderCredentialSyncResult.synced);
      expect(cloud.credentials.values, [_geminiKey]);
    }

    await saveOnPhone();

    await tv.start();
    await AiTranslationCredentialsService.clearGeminiApiKey();
    await OrvixAccountService.aiTranslationKeyRemoved();
    expect(cloud.credentials, isEmpty);

    // A sync on the phone still respects the removal; saving does not.
    await phone.start();
    expect(cloud.credentials, isEmpty);
    await saveOnPhone();

    await tv.start();
    expect(await AiTranslationCredentialsService.geminiApiKey(), _geminiKey);
  });

  test('so is a debrid key that is connected again', () async {
    internet.host(
      'api.torbox.app',
      (request, response) => replyJson(response, {
        'success': true,
        'data': {'id': 1, 'email': LocalOrvixCloud.email, 'plan': 1},
      }),
    );
    Future<void> connectOnPhone() async {
      await phone.start();
      await TorBoxService().connectWithApiKey(_torboxKey);
      expect(await OrvixAccountService.providerConnected(CloudProvider.torbox),
          ProviderCredentialSyncResult.synced);
      expect(cloud.credentials.values, [_torboxKey]);
    }

    await connectOnPhone();

    await tv.start();
    await TorBoxService().logout();
    await OrvixAccountService.providerDisconnected(CloudProvider.torbox);
    expect(cloud.credentials, isEmpty);

    await connectOnPhone();
  });
}
