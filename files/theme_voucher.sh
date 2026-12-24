#!/bin/sh

# ===== PORTAL SETTINGS =====
CONF_FILE="/etc/opennds/tg_bot.conf"
[ -f "$CONF_FILE" ] && . "$CONF_FILE"

VOUCHER_ROLL="${VOUCHER_ROLL:-/tmp/ndslog/vouchers.txt}"
LOCK_DIR="/tmp/ndslog/.vouchers.lock"
PORTAL_TITLE="Guest Wi-Fi"
PORTAL_SUBTITLE="Enter your one-time access code"
# ===========================

title="theme_guest_voucher"

lock_acquire() {
	mkdir -p "$(dirname "$LOCK_DIR")"
	tries=0
	while ! mkdir "$LOCK_DIR" 2>/dev/null; do
		tries=$((tries + 1))
		if [ "$tries" -ge 10 ]; then
			rm -rf "$LOCK_DIR"
			mkdir "$LOCK_DIR" 2>/dev/null && break
		fi
		sleep 1 2>/dev/null || true
	done
}

lock_release() {
	rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR"
}

generate_splash_sequence() {
	if [ -n "$voucher" ]; then
		voucher_clean=$(printf '%s' "$voucher" | sed 's/%20//g; s/+//g' | tr -d ' \t\r\n' | tr 'A-Z' 'a-z')
		check_voucher "$voucher_clean"
		status=$?

		case "$status" in
			0)
				landing_page "$voucher_clean"
				footer
				;;
			1)
				login_form "Invalid code format (example: 1234-abcd)."
				footer
				;;
			2)
				login_form "Code not found or already used."
				footer
				;;
			3)
				login_form "This code has already been used."
				footer
				;;
			4)
				login_form "Access code list not found. Please contact the administrator."
				footer
				;;
		esac
	fi

	login_form ""
	footer
}

check_voucher() {
	code_in="$1"

	if ! printf '%s' "$code_in" | grep -Eq '^[a-z0-9-]{4,24}$'; then
		return 1
	fi

	if [ ! -f "$VOUCHER_ROLL" ]; then
		return 4
	fi

	found=0
	while IFS=',' read -r v_code v_drate v_urate v_dquota v_uquota v_sess v_used || [ -n "$v_code" ]; do
		v_code_clean=$(printf '%s' "$v_code" | tr -d ' \t\r' | tr 'A-Z' 'a-z')
		case "$v_code_clean" in
			""|\#*) continue ;;
		esac

		if [ "$v_code_clean" = "$code_in" ]; then
			found=1
			v_used_clean=$(printf '%s' "$v_used" | tr -d ' \t\r')
			[ -z "$v_used_clean" ] && v_used_clean="0"

			if [ "$v_used_clean" != "0" ]; then
				return 3
			fi

			download_rate="${v_drate:-0}"
			upload_rate="${v_urate:-0}"
			download_quota="${v_dquota:-0}"
			upload_quota="${v_uquota:-0}"
			session_length="${v_sess:-0}"
			quotas="$session_length $upload_rate $download_rate $upload_quota $download_quota"
			return 0
		fi
	done < "$VOUCHER_ROLL"

	if [ "$found" -eq 0 ]; then
		return 2
	fi
}

remove_voucher() {
	code_in="$1"
	lock_acquire
	tmp_roll="${VOUCHER_ROLL}.tmp.$$"
	remaining=0

	: > "$tmp_roll"
	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_drate v_urate v_dquota v_uquota v_sess v_used || [ -n "$v_code" ]; do
			v_code_clean=$(printf '%s' "$v_code" | tr -d ' \t\r' | tr 'A-Z' 'a-z')
			[ -z "$v_code_clean" ] && continue
			if [ "$v_code_clean" != "$code_in" ]; then
				v_used_clean=$(printf '%s' "$v_used" | tr -d '\r')
				printf '%s,%s,%s,%s,%s,%s,%s\n' \
					"$v_code" "$v_drate" "$v_urate" "$v_dquota" "$v_uquota" "$v_sess" "${v_used_clean:-0}" >> "$tmp_roll"
				remaining=$((remaining + 1))
			fi
		done < "$VOUCHER_ROLL"
	fi

	mv "$tmp_roll" "$VOUCHER_ROLL"
	lock_release

	if [ -n "$BOT_TOKEN" ] && [ -n "$ADMIN_CHAT_ID" ]; then
		notify_tg_used "$code_in" "$session_length" "$remaining" </dev/null >/dev/null 2>&1 &
	fi
}

notify_tg_used() {
	used_c="$1"
	sess_m="${2:-0}"
	rem_n="${3:-0}"

	if [ "$sess_m" -gt 0 ] 2>/dev/null; then
		t_txt="${sess_m} min"
	else
		t_txt="unlimited"
	fi

	msg="Code <code>${used_c}</code> activated and removed (${t_txt}).
Remaining active codes: <b>${rem_n}</b>"

	curl -sS --connect-timeout 5 --max-time 10 \
		-X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
		--data-urlencode "chat_id=${ADMIN_CHAT_ID}" \
		--data-urlencode "text=${msg}" \
		-d "parse_mode=HTML" >/dev/null 2>&1
}

header() {
	gatewayurl=$(printf "${gatewayurl//%/\\x}")
	cat << HTML
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1.0">
<meta http-equiv="Cache-Control" content="no-cache, no-store, must-revalidate">
<meta http-equiv="Pragma" content="no-cache">
<meta http-equiv="Expires" content="0">
<title>$PORTAL_TITLE</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{
	min-height:100vh;
	display:flex;
	align-items:center;
	justify-content:center;
	padding:20px;
	font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;
	background:radial-gradient(circle at top,#1e293b 0%,#0f172a 55%,#020617 100%);
	color:#f8fafc;
}
.card{
	width:100%;
	max-width:390px;
	padding:34px 28px 28px;
	border-radius:22px;
	background:rgba(30,41,59,0.72);
	border:1px solid rgba(148,163,184,0.18);
	box-shadow:0 24px 48px rgba(0,0,0,0.45);
	text-align:center;
}
.badge{
	width:64px;
	height:64px;
	margin:0 auto 20px;
	border-radius:18px;
	display:flex;
	align-items:center;
	justify-content:center;
	background:linear-gradient(135deg,#3b82f6,#06b6d4);
	box-shadow:0 10px 24px rgba(59,130,246,0.35);
}
.badge.ok{
	background:linear-gradient(135deg,#10b981,#059669);
	box-shadow:0 10px 24px rgba(16,185,129,0.35);
}
.badge.fail{
	background:linear-gradient(135deg,#ef4444,#dc2626);
	box-shadow:0 10px 24px rgba(239,68,68,0.35);
}
h1{font-size:23px;font-weight:700;letter-spacing:-0.3px;margin-bottom:8px}
.sub{font-size:14px;line-height:1.45;color:#94a3b8;margin-bottom:24px}
.err{
	background:rgba(239,68,68,0.14);
	border:1px solid rgba(239,68,68,0.4);
	color:#fca5a5;
	font-size:13px;
	padding:10px 12px;
	border-radius:12px;
	margin-bottom:16px;
}
.field{
	width:100%;
	padding:14px 16px;
	font-size:18px;
	text-align:center;
	letter-spacing:2px;
	color:#f8fafc;
	background:rgba(15,23,42,0.75);
	border:1.5px solid rgba(148,163,184,0.28);
	border-radius:14px;
	outline:none;
	transition:border-color .2s,box-shadow .2s;
	margin-bottom:14px;
}
.field:focus{
	border-color:#38bdf8;
	box-shadow:0 0 0 4px rgba(56,189,248,0.18);
}
.field::placeholder{color:#64748b;letter-spacing:0}
.btn{
	width:100%;
	padding:14px 18px;
	font-size:16px;
	font-weight:600;
	color:#fff;
	background:linear-gradient(135deg,#3b82f6,#2563eb);
	border:none;
	border-radius:14px;
	cursor:pointer;
	display:inline-block;
	text-decoration:none;
	box-shadow:0 8px 20px rgba(37,99,235,0.35);
	transition:transform .12s,opacity .2s;
}
.btn:active{transform:scale(0.98)}
.foot{
	margin-top:22px;
	padding-top:16px;
	border-top:1px solid rgba(148,163,184,0.12);
	font-size:12px;
	color:#64748b;
	line-height:1.4;
}
</style>
</head>
<body>
<div class="card">
HTML
}

login_form() {
	errmsg="$1"
	cat << HTML
	<div class="badge">
		<svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
			<path d="M5 12.55a11 11 0 0 1 14.08 0"/>
			<path d="M1.42 9a16 16 0 0 1 21.16 0"/>
			<path d="M8.53 16.11a6 6 0 0 1 6.95 0"/>
			<line x1="12" y1="20" x2="12.01" y2="20"/>
		</svg>
	</div>
	<h1>$PORTAL_TITLE</h1>
	<p class="sub">$PORTAL_SUBTITLE</p>
HTML
	if [ -n "$errmsg" ]; then
		echo "<div class=\"err\">$errmsg</div>"
	fi
	cat << HTML
	<form action="/opennds_preauth/" method="get">
		<input type="hidden" name="fas" value="$fas">
		<input class="field" type="text" name="voucher" placeholder="xxxx-xxxx" autocomplete="off" autocapitalize="none" required autofocus>
		<button class="btn" type="submit">Connect</button>
	</form>
	<div class="foot">Each code can only be used once. By connecting, you agree to the network terms of use.</div>
HTML
}

landing_page() {
	used_code="$1"
	originurl=$(printf "${originurl//%/\\x}")
	gatewayurl=$(printf "${gatewayurl//%/\\x}")
	[ -z "$originurl" ] && originurl="https://google.com"

	userinfo="$title - $used_code"
	auth_log

	if [ "$ndsstatus" = "authenticated" ]; then
		remove_voucher "$used_code"

		if [ "$session_length" -gt 0 ] 2>/dev/null; then
			sess_msg="Access granted for $session_length min. You can close this window."
		else
			sess_msg="You are now connected to the Internet. You can close this window."
		fi

		cat << HTML
	<div class="badge ok">
		<svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round">
			<polyline points="20 6 9 17 4 12"/>
		</svg>
	</div>
	<h1>Access Granted</h1>
	<p class="sub">$sess_msg</p>
	<a class="btn" href="$originurl">Continue to Internet</a>
	<div class="foot">$PORTAL_TITLE &bull; Code: $used_code</div>
HTML
	else
		cat << HTML
	<div class="badge fail">
		<svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round">
			<line x1="18" y1="6" x2="6" y2="18"/>
			<line x1="6" y1="6" x2="18" y2="18"/>
		</svg>
	</div>
	<h1>Connection Failed</h1>
	<p class="sub">Unable to authorize your device. Your code is still valid &mdash; please try again.</p>
	<form action="/opennds_preauth/" method="get">
		<input type="hidden" name="fas" value="$fas">
		<button class="btn" type="submit">Try Again</button>
	</form>
HTML
	fi
}

display_terms() {
	cat << HTML
	<h1>Terms of Use</h1>
	<p class="sub">Guest Wi-Fi is provided for Internet access. Spamming and unlawful activity are strictly prohibited.</p>
	<form action="/opennds_preauth/" method="get">
		<input type="hidden" name="fas" value="$fas">
		<button class="btn" type="submit">Back</button>
	</form>
HTML
	footer
}

footer() {
	cat << HTML
</div>
</body>
</html>
HTML
	exit 0
}

# Default quotas (overridden by values from vouchers.txt)
session_length="0"
upload_rate="0"
download_rate="0"
upload_quota="0"
download_quota="0"
quotas="$session_length $upload_rate $download_rate $upload_quota $download_quota"

ndscustomparams=""
ndscustomimages=""
ndscustomfiles=""
ndsparamlist="$ndsparamlist $ndscustomparams $ndscustomimages $ndscustomfiles"

additionalthemevars="voucher"
fasvarlist="$fasvarlist $additionalthemevars"
userinfo="$title"
