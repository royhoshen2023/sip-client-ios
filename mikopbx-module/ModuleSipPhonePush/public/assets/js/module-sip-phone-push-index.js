/* global globalRootUrl, globalTranslate, Form */
var ModuleSipPhonePush = {
	$formObj: $('#module-sip-phone-push-form'),
	$mode: $('#push_mode'),

	validateRules: {
		relayUrl: {
			identifier: 'relay_url',
			rules: [{ type: 'sipPhoneRelayUrl', prompt: globalTranslate.module_sipphonepush_ValidateRelayUrl }],
		},
		teamId: {
			identifier: 'team_id',
			rules: [{ type: 'sipPhoneOwnKeyId', prompt: globalTranslate.module_sipphonepush_ValidateTeamId }],
		},
		keyId: {
			identifier: 'key_id',
			rules: [{ type: 'sipPhoneOwnKeyId', prompt: globalTranslate.module_sipphonepush_ValidateKeyId }],
		},
		waitSeconds: {
			identifier: 'wait_seconds',
			rules: [{ type: 'integer[3..30]', prompt: globalTranslate.module_sipphonepush_ValidateWait }],
		},
	},

	mode: function () {
		return ModuleSipPhonePush.$mode.val() === 'own' ? 'own' : 'relay';
	},

	// Shows the relay address or the Apple key fields, whichever the chosen mode uses.
	showModeFields: function () {
		var own = ModuleSipPhonePush.mode() === 'own';
		$('#relay-settings').toggle(!own);
		$('#own-key-settings').toggle(own);
	},

	initialize: function () {
		// Team ID and Key ID are needed only with this PBX's own key.
		$.fn.form.settings.rules.sipPhoneOwnKeyId = function (value) {
			return ModuleSipPhonePush.mode() !== 'own' || /^[A-Za-z0-9]{10}$/.test(value);
		};
		$.fn.form.settings.rules.sipPhoneRelayUrl = function (value) {
			return value === '' || /^https:\/\/[^\s\/]+/.test(value);
		};

		ModuleSipPhonePush.$mode.dropdown({ onChange: ModuleSipPhonePush.showModeFields });
		ModuleSipPhonePush.showModeFields();

		Form.$formObj = ModuleSipPhonePush.$formObj;
		Form.url = globalRootUrl + 'module-sip-phone-push/module-sip-phone-push/save';
		Form.validateRules = ModuleSipPhonePush.validateRules;
		Form.cbBeforeSendForm = function (settings) {
			var result = settings;
			result.data = ModuleSipPhonePush.$formObj.form('get values');
			return result;
		};
		Form.cbAfterSendForm = function () {
			// Never keep the pasted key in the page after saving.
			ModuleSipPhonePush.$formObj.form('set value', 'auth_key', '');
		};
		Form.initialize();
	},
};

$(document).ready(function () {
	ModuleSipPhonePush.initialize();
});
