'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require poll';
'require uci';

var callStatus = rpc.declare({
	object: 'pw2panel',
	method: 'status'
});

var callService = rpc.declare({
	object: 'pw2panel',
	method: 'service',
	params: ['op']
});

var callSetPassword = rpc.declare({
	object: 'pw2panel',
	method: 'set_password',
	params: ['password']
});

var callApply = rpc.declare({
	object: 'pw2panel',
	method: 'apply'
});

return view.extend({
	load: function () {
		return Promise.all([
			callStatus(),
			uci.load('pw2panel')
		]);
	},

	renderStatusCard: function (st) {
		var running = !!(st && st.running);
		var pw2Running = !!(st && st.passwall2_running);
		var url = (st && st.url) || 'http://op.passwall';
		var backupUrl = (st && st.backup_url) || '';

		return E('div', { 'class': 'cbi-section', 'id': 'pw2-status-box' }, [
			E('h3', {}, _('运行状态与快捷控制')),
			E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:12px;align-items:center;justify-content:space-between;padding:8px 0;' }, [
				E('div', {}, [
					E('div', { 'style': 'margin-bottom:6px;' }, [
						E('strong', {}, _('面板状态：')),
						running
							? E('span', { 'style': 'color:#10b981;font-weight:bold;' }, '● ' + _('运行中'))
							: E('span', { 'style': 'color:#ef4444;font-weight:bold;' }, '● ' + _('已停止')),
						E('span', { 'style': 'margin-left:16px;' }, [
							E('strong', {}, _('PassWall 2：')),
							pw2Running
								? E('span', { 'style': 'color:#10b981;font-weight:bold;' }, _('运行中'))
								: E('span', { 'style': 'color:#94a3b8;' }, _('未运行'))
						])
					]),
					E('div', { 'style': 'margin-bottom:4px;' }, [
						E('strong', {}, _('快捷访问地址：')),
						E('a', { 'href': url, 'target': '_blank', 'rel': 'noopener noreferrer', 'style': 'font-weight:bold;' }, url),
						backupUrl ? E('span', { 'style': 'margin-left:12px;color:#64748b;' }, _('备用地址：') + backupUrl) : ''
					])
				]),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;' }, [
					E('button', {
						'class': 'btn cbi-button cbi-button-apply',
						'type': 'button',
						'click': ui.createHandlerFn(this, function () {
							return callService('start').then(function () {
								ui.addNotification(null, E('p', _('已启动 PassWall2 快捷面板')), 'info');
							});
						})
					}, _('启动')),
					E('button', {
						'class': 'btn cbi-button cbi-button-action',
						'type': 'button',
						'click': ui.createHandlerFn(this, function () {
							return callService('restart').then(function () {
								ui.addNotification(null, E('p', _('已重启 PassWall2 快捷面板')), 'info');
							});
						})
					}, _('重启')),
					E('button', {
						'class': 'btn cbi-button cbi-button-reset',
						'type': 'button',
						'click': ui.createHandlerFn(this, function () {
							return callService('stop').then(function () {
								ui.addNotification(null, E('p', _('已停止 PassWall2 快捷面板')), 'info');
							});
						})
					}, _('停止'))
				])
			])
		]);
	},

	render: function (data) {
		var status = data[0] || {};
		var m, s, o;

		m = new form.Map('pw2panel', _('PassWall2 快捷面板'),
			_('为 PassWall2 提供免登录 OpenWrt 的独立快捷 Web 管理界面（支持自定义域名与命令行 pw2 管理）。'));

		s = m.section(form.NamedSection, 'main', 'pw2panel', _('基础配置'));
		s.anonymous = false;
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', _('启用快捷面板'), _('开启后将自动启动独立面板并注册域名解析'));
		o.rmempty = false;

		o = s.option(form.Value, 'domain', _('快捷域名'), _('局域网访问域名，例如 op.passwall'));
		o.default = 'op.passwall';
		o.rmempty = false;
		o.validate = function (section_id, value) {
			if (!value || !/^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$/.test(value)) {
				return _('请输入合法的域名格式，如 op.passwall');
			}
			return true;
		};

		o = s.option(form.ListValue, 'access_mode', _('访问模式'), _('免端口模式通过局域网虚拟别名 IP 转发 80 端口，不与 LuCI 冲突'));
		o.value('alias', _('免端口访问 (http://域名)'));
		o.value('port', _('独立端口访问 (http://域名:端口)'));
		o.default = 'alias';

		o = s.option(form.Value, 'alias_ip', _('虚拟别名 IP'), _('免端口模式下绑定的局域网虚拟 IP，请勿与 LAN 网段或 198.18.0.0/15 冲突'));
		o.default = '10.254.254.254';
		o.datatype = 'ip4addr';
		o.depends('access_mode', 'alias');

		o = s.option(form.Value, 'port', _('监听端口'), _('独立面板 uhttpd 实际监听的端口'));
		o.default = '8088';
		o.datatype = 'port';
		o.rmempty = false;

		o = s.option(form.Value, 'session_ttl', _('会话有效期 (秒)'), _('快捷面板登录状态保持时间，默认 86400 秒'));
		o.default = '86400';
		o.datatype = 'uinteger';

		var statusNode = this.renderStatusCard(status);
		var self = this;

		var pwInput1 = E('input', { 'type': 'password', 'class': 'cbi-input-text', 'placeholder': _('请输入新密码 (至少4位)') });
		var pwInput2 = E('input', { 'type': 'password', 'class': 'cbi-input-text', 'placeholder': _('请再次确认新密码') });
		var pwSection = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('修改面板管理密码')),
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('新管理密码')),
				E('div', { 'class': 'cbi-value-field' }, pwInput1)
			]),
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('确认新密码')),
				E('div', { 'class': 'cbi-value-field' }, [
					pwInput2,
					E('div', { 'style': 'margin-top:8px;' }, [
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-save',
							'click': function () {
								var p1 = pwInput1.value || '';
								var p2 = pwInput2.value || '';
								if (p1.length < 4) {
									ui.addNotification(null, E('p', _('新密码长度不能少于 4 位')), 'error');
									return;
								}
								if (p1 !== p2) {
									ui.addNotification(null, E('p', _('两次输入的密码不一致')), 'error');
									return;
								}
								callSetPassword(p1).then(function (res) {
									if (res && res.ok) {
										pwInput1.value = '';
										pwInput2.value = '';
										ui.addNotification(null, E('p', _('快捷面板管理密码已更新')), 'info');
									} else {
										ui.addNotification(null, E('p', _('密码修改失败')), 'error');
									}
								});
							}
						}, _('保存新密码'))
					])
				])
			])
		]);

		poll.add(function () {
			return callStatus().then(function (st) {
				var oldEl = document.getElementById('pw2-status-box');
				if (oldEl && oldEl.parentNode) {
					oldEl.parentNode.replaceChild(self.renderStatusCard(st), oldEl);
				}
			});
		}, 5);

		return m.render().then(function (formEl) {
			return E('div', {}, [statusNode, formEl, pwSection]);
		});
	},

	handleSaveApply: function (ev) {
		return this.super('handleSaveApply', [ev]).then(function () {
			return callApply();
		});
	}
});
