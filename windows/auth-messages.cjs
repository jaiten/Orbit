const messages = {
  invalid_credentials: "Email or password is incorrect. Try again or choose Forgot password?",
  email_not_confirmed: "Confirm your email before signing in. You can resend the email under Email confirmation.",
  otp_expired: "That code is invalid or expired. Request a new one and use the newest email.",
  over_email_send_rate_limit: "Too many emails were requested. Wait a while before trying again.",
  over_request_rate_limit: "Too many attempts. Wait a few minutes, then try again.",
  email_address_not_authorized: "Orbit couldn’t send an email to this address. Contact Orbit support for help.",
  email_address_invalid: "Check your email address and try again.",
  email_exists: "An account already uses this email. Sign in or choose Forgot password?",
  user_already_exists: "An account already uses this email. Sign in or choose Forgot password?",
  weak_password: "Choose a stronger password with at least 8 characters.",
  same_password: "Choose a password different from your current one.",
  reauthentication_needed: "Sign out and sign in again before changing your password.",
};

const retry = {
  in: "Couldn’t sign in. Try again in a moment.",
  up: "Couldn’t create your account. Try again in a moment.",
  recover: "Couldn’t send a password reset email. Try again in a moment.",
  resend: "Couldn’t resend the confirmation email. Try again in a moment.",
  "email-code": "Couldn’t send a sign-in code. Try again in a moment.",
  verify: "Couldn’t verify the code. Check the newest email or request another code.",
  password: "Couldn’t change your password. Try again in a moment.",
  out: "Couldn’t sign out. Try again in a moment.",
  delete: "Couldn’t delete your account. Try again in a moment.",
};

function authErrorMessage(error, mode) {
  if (mode === "verify" && error?.code === "invalid_credentials") return messages.otp_expired;
  if (Object.hasOwn(messages, error?.code)) return messages[error.code];
  if (error?.status === 429) return messages.over_request_rate_limit;
  if (
    (error?.name === "AuthRetryableFetchError" && !error.status) ||
    error?.status === 0 ||
    /^(fetch failed|Failed to fetch)$/i.test(error?.message)
  )
    return "Couldn’t reach Orbit. Check your internet connection and try again.";
  // Keep local feedback that helps users recover without exposing backend or IPC details.
  if (error?.message === "This planner belongs to another account. Sign in with the original account.")
    return error.message;
  if (error?.message === "Sync is finishing. Please try again.") return error.message;
  if (error?.message === "Use at least 8 characters") return "Choose a password with at least 8 characters.";
  if (mode === "in" && /^Invalid login credentials$/i.test(error?.message)) return messages.invalid_credentials;
  return Object.hasOwn(retry, mode) ? retry[mode] : "Couldn’t complete the account request. Try again.";
}

module.exports = { authErrorMessage };
