// 这个示例的全部用户可见文案。代码里只引用常量，`{...}` 由 fill 系列替换。
module app

pub const msg_no_lib = 'contacts: sqlite3 library not found (tried: {libs}); pass -lib <path> or set V_SQLITE_DLL'
pub const msg_no_db = 'contacts: cannot open database `{path}`: {why}'
pub const msg_bad_id = 'contacts: bad contact id `{id}`'
pub const msg_no_contact = 'contacts: contact {id} not found'

// 表单校验文案（直接展示在页面上）。
pub const msg_name_required = '姓名不能为空'

// 登录/会话相关。
pub const msg_title_login = '登录'
pub const msg_login_bad = '用户名或密码不正确'
pub const msg_login_store = 'contacts: cannot create session'
pub const msg_csrf_failed = 'contacts: CSRF token missing or invalid'

// 页面标题与按钮文案。
pub const msg_title_list = '通讯录'
pub const msg_title_new = '新增联系人'
pub const msg_title_edit = '编辑联系人'
pub const msg_button_save = '保存'

pub fn fill1(tpl string, k1 string, v1 string) string {
	return tpl.replace('{' + k1 + '}', v1)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return tpl.replace('{' + k1 + '}', v1).replace('{' + k2 + '}', v2)
}
