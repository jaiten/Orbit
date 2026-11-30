import Foundation

enum AuthInput {
    /// A basic form check; the authentication service remains responsible for acceptance.
    static func validEmail(_ email: String) -> Bool {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: #"^[^\s@]+@[^\s@.]+(?:\.[^\s@.]+)+$"#, options: .regularExpression) != nil
    }

    static func errorMessage(code: String?, status: Int, path: String) -> String {
        switch code {
        case "invalid_credentials" where path == "/auth/v1/verify", "otp_expired":
            return "That code is invalid or expired. Request a new one and use the newest email."
        case "invalid_credentials":
            return "Email or password is incorrect. Try again or choose Forgot password?"
        case "email_not_confirmed":
            return "Confirm your email before signing in. You can resend the email under Email confirmation."
        case "over_email_send_rate_limit":
            return "Too many emails were requested. Wait a while before trying again."
        case "over_request_rate_limit":
            return "Too many attempts. Wait a few minutes, then try again."
        case "email_address_not_authorized":
            return "Orbit couldn’t send an email to this address. Contact Orbit support for help."
        case "email_address_invalid":
            return "Check your email address and try again."
        case "email_exists", "user_already_exists":
            return "An account already uses this email. Sign in or choose Forgot password?"
        case "weak_password":
            return "Choose a stronger password with at least 8 characters."
        case "same_password":
            return "Choose a password different from your current one."
        case "reauthentication_needed":
            return "Sign out and sign in again before changing your password."
        default:
            if status == 429 { return "Too many attempts. Wait a few minutes, then try again." }
            if path.contains("grant_type=pkce") {
                return "That password reset link couldn’t be used. Request a fresh email and open it on this device."
            }
            switch String(path.split(separator: "?", maxSplits: 1).first ?? "") {
            case "/auth/v1/signup": return "Couldn’t create your account. Try again in a moment."
            case "/auth/v1/recover": return "Couldn’t send a password reset email. Try again in a moment."
            case "/auth/v1/resend": return "Couldn’t resend the confirmation email. Try again in a moment."
            case "/auth/v1/verify": return "Couldn’t verify the code. Check the newest email or request another code."
            case "/auth/v1/user": return "Couldn’t change your password. Try again in a moment."
            case "/auth/v1/logout": return "Couldn’t sign out. Try again in a moment."
            default: return "Couldn’t sign in. Try again in a moment."
            }
        }
    }
}
