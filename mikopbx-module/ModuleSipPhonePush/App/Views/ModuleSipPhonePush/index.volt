{{ form(['action': 'module-sip-phone-push/module-sip-phone-push/save', 'method': 'post', 'role': 'form', 'class': 'ui large form', 'id': 'module-sip-phone-push-form']) }}
    {{ form.render('id') }}

    <div class="ui info message">
        {{ t._('module_sipphonepush_Intro') }}
    </div>

    <h4 class="ui dividing header">{{ t._('module_sipphonepush_ModeHeader') }}</h4>

    <div class="ten wide field">
        <label>{{ t._('module_sipphonepush_PushMode') }}</label>
        {{ form.render('push_mode') }}
    </div>

    <div id="relay-settings">
        <div class="ui message">{{ t._('module_sipphonepush_RelayInfo') }}</div>
        <div class="ten wide field">
            <label>{{ t._('module_sipphonepush_RelayUrl') }}</label>
            {{ form.render('relay_url') }}
        </div>
    </div>

    <div id="own-key-settings">
    <h4 class="ui dividing header">{{ t._('module_sipphonepush_ApnsHeader') }}</h4>
    <div class="ui message">{{ t._('module_sipphonepush_OwnKeyInfo') }}</div>

    <div class="four wide field">
        <label>{{ t._('module_sipphonepush_TeamId') }}</label>
        {{ form.render('team_id') }}
    </div>

    <div class="four wide field">
        <label>{{ t._('module_sipphonepush_KeyId') }}</label>
        {{ form.render('key_id') }}
    </div>

    <div class="ten wide field">
        <label>{{ t._('module_sipphonepush_AuthKey') }}</label>
        {% if keyIsSet %}
            <div class="ui green text">{{ t._('module_sipphonepush_AuthKeyStored') }}</div>
        {% endif %}
        {{ form.render('auth_key') }}
    </div>
    </div>

    <div class="field">
        <label>{{ t._('module_sipphonepush_WaitSeconds') }}</label>
        {{ form.render('wait_seconds') }}
    </div>

    {{ partial("partials/submitbutton", ['indexurl': 'module-sip-phone-push/module-sip-phone-push/index']) }}
</form>

<h4 class="ui dividing header">{{ t._('module_sipphonepush_DevicesHeader') }}</h4>
{% if devices|length == 0 %}
    <p>{{ t._('module_sipphonepush_NoDevices') }}</p>
{% else %}
    <table class="ui very basic compact table">
        <thead>
        <tr>
            <th>{{ t._('module_sipphonepush_ColExtension') }}</th>
            <th>{{ t._('module_sipphonepush_ColApp') }}</th>
            <th>{{ t._('module_sipphonepush_ColToken') }}</th>
            <th>{{ t._('module_sipphonepush_ColSeen') }}</th>
        </tr>
        </thead>
        <tbody>
        {% for device in devices %}
            <tr>
                <td>{{ device['extension'] }}</td>
                <td>{{ device['app'] }}{% if device['sandbox'] %} <span class="ui mini label">sandbox</span>{% endif %}</td>
                <td><code>{{ device['token'] }}</code></td>
                <td>{{ device['seen'] }}</td>
            </tr>
        {% endfor %}
        </tbody>
    </table>
{% endif %}
