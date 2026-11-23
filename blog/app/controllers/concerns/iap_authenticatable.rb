require "googleauth"

# Signs a visitor in from Google Cloud Identity-Aware Proxy (IAP).
#
# Identity comes from one place only: the signed header X-Goog-IAP-JWT-Assertion, checked for
# signature, issuer and audience. The plain header X-Goog-Authenticated-User-Email is never read,
# because any client can send it whenever a request reaches the app without passing through IAP
# (a public run.app URL, a load balancer path that skips IAP, another service in the same network).
#
# IAP login is OFF unless the deployment sets IAP_AUDIENCE to the audience of its own IAP resource
# (see docs/ENV_VAR_NAMES.md). A deployment without IAP in front must leave it unset.
module IapAuthenticatable
  extend ActiveSupport::Concern

  IAP_JWT_HEADER = "X-Goog-IAP-JWT-Assertion"

  # IAP_MOCK_EMAIL may sign somebody in only in development and test.
  def self.mock_login_allowed?(env = Rails.env)
    env.local?
  end

  included do
    before_action :authenticate_via_iap, prepend: true
  end

  private

  def authenticate_via_iap
    iap_email = verified_iap_email
    using_mock = false
    if iap_email.blank? && (iap_email = mock_iap_email).present?
      using_mock = true
    end
    return if iap_email.blank?

    # Defense-in-depth: check against application-level allowlist if defined
    unless allowed_iap_user?(iap_email)
      Rails.logger.warn "[IAP] Access denied for #{iap_email}: not in IAP_ALLOWED_USERS list."
      flash.now[:alert] = "⛔ Access Denied: #{iap_email} is not in the IAP allowlist."
      return
    end

    # Always surface a prominent warning when IAP_MOCK_EMAIL is active so students
    # never mistake a simulated environment variable for real Google Cloud IAP!
    if using_mock
      flash.now[:alert] = "⚠️ This is a fake IAP login based on ENV[IAP_MOCK_EMAIL] (#{iap_email}) — do NOT use in prod!!!"
    end

    # Already signed in as this user: keep the session. This callback runs before
    # require_authentication, so the session behind the cookie has to be loaded here first.
    return if resume_session&.user&.email_address == iap_email

    # Auto-find or create the user with a secure random password
    is_new = false
    user = User.find_by(email_address: iap_email)
    unless user
      user = User.create!(
        email_address: iap_email,
        password: SecureRandom.hex(16),
        created_via: "iap",
        description: "Auto-generated as logged in from IAP allow listed users"
      )

      is_new = true
    end


    start_new_session_for(user)

    if using_mock
      flash.now[:notice] = "⚠️ Simulated IAP login via ENV[IAP_MOCK_EMAIL] -> User ##{user.id} (#{user.email_address})#{is_new ? ' just created!' : ''}"
    elsif is_new
      flash.now[:notice] = "🛡️ Login recognized by IAP -> User ##{user.id} (#{user.email_address}) just created!"
    else
      flash.now[:notice] = "🛡️ Login recognized by IAP -> User ##{user.id} (#{user.email_address})"
    end
  end

  # The email of the Google identity that IAP authenticated, or nil.
  #
  # nil means "treat this request as anonymous": IAP login is off, there is no assertion, or the
  # assertion did not verify. The normal sign-in page keeps working in all three cases.
  def verified_iap_email
    audience = ENV["IAP_AUDIENCE"].to_s.strip
    return if audience.empty?

    assertion = request.headers[IAP_JWT_HEADER]
    return if assertion.blank?

    # Checks the ES256 signature against Google's IAP public keys (downloaded once, then cached),
    # the issuer (https://cloud.google.com/iap), the expiry and the audience. The audience must
    # never be nil here: without it a token minted for any other IAP-protected app would pass.
    payload = Google::Auth::IDTokens.verify_iap(assertion, aud: audience)
    normalize_iap_email(payload["email"])
  rescue StandardError => e
    # Fail closed, and never raise from here: a bad token or an unreachable key server must not
    # turn into a 500 or into a login. The reason goes to the log (for a wrong audience it shows
    # the audience IAP really sent, which is the value IAP_AUDIENCE needs); the token never does.
    reason = e.message.to_s
    reason = reason.gsub(assertion, "[FILTERED]") if assertion.present?
    Rails.logger.warn "[IAP] Ignoring #{IAP_JWT_HEADER}, request continues as anonymous: #{e.class.name}: #{reason.truncate(300)}"
    nil
  end

  # IAP_MOCK_EMAIL simulates an IAP login on a laptop. It works in development and test only.
  def mock_iap_email
    mock = ENV["IAP_MOCK_EMAIL"]
    return if mock.blank?

    unless IapAuthenticatable.mock_login_allowed?
      Rails.logger.warn "[IAP] IAP_MOCK_EMAIL is set but ignored outside development and test. Remove it from this deployment."
      return
    end

    normalize_iap_email(mock)
  end

  # The email claim of the IAP token has no prefix; the namespaced form
  # 'accounts.google.com:user@example.com' is still accepted for IAP_MOCK_EMAIL values.
  def normalize_iap_email(raw)
    raw.to_s.sub(/\Aaccounts\.google\.com:/i, "").strip.downcase.presence
  end

  def allowed_iap_user?(email)
    raw_allowed = ENV["IAP_ALLOWED_USERS"]
    return true if raw_allowed.blank?

    allowed_list = raw_allowed.to_s.split(",").map(&:strip).map(&:downcase).reject(&:blank?)
    allowed_list.include?(email.downcase)
  end
end
