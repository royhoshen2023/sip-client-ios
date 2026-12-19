/* global globalRootUrl, globalTranslate, Form */
var ModuleSipPhonePush = {
	$formObj: $('#module-sip-phone-push-form'),

	validateRules: {
		teamId: {
			identifier: 'team_id',
			rules: [{ type: 'regExp[/^[A-Za-z0-9]{10}$/]', prompt: globalTranslate.module_sipphonepush_ValidateTeamId }],
		},
		keyId: {
			identifier: 'key_id',
			rules: [{ type: 'regExp[/^[A-Za-z0-9]{10}$/]', prompt: globalTranslate.module_sipphonepush_ValidateKeyId }],
		},
		waitSeconds: {
			identifier: 'wait_seconds',
			rules: [{ type: 'integer[3..30]', prompt: globalTranslate.module_sipphonepush_ValidateWait }],
		},
	},

	initialize: function () {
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
