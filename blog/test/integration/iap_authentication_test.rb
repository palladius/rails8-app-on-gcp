require "test_helper"
require "googleauth"

# Identity-Aware Proxy (IAP) login.
#
# The rule under test: identity comes only from the signed header X-Goog-IAP-JWT-Assertion, and
# only when the deployment has switched IAP login on with IAP_AUDIENCE. The plain header
# X-Goog-Authenticated-User-Email can be sent by any client and must never start a session.
#
# No test here talks to the network: tokens are signed with a key generated in this file, and the
# verifier of the googleauth gem reads the matching public key from a static key source.
class IapAuthenticationTest < ActionDispatch::IntegrationTest
  PLAIN_HEADER = "X-Goog-Authenticated-User-Email"
  JWT_HEADER = "X-Goog-IAP-JWT-Assertion"
  AUDIENCE = "/projects/123456789012/global/backendServices/9876543210"
  OTHER_AUDIENCE = "/projects/123456789012/locations/europe-west1/services/someone-elses-service"
  IAP_ISSUER = "https://cloud.google.com/iap"
  KEY_ID = "test-iap-key"

  IAP_KEY = OpenSSL::PKey::EC.generate("prime256v1")
  ATTACKER_KEY = OpenSSL::PKey::EC.generate("prime256v1")

  setup do
    @saved_env = %w[IAP_AUDIENCE IAP_MOCK_EMAIL IAP_ALLOWED_USERS].to_h { |name| [ name, ENV.delete(name) ] }
  end

  teardown do
    @saved_env.each { |name, value| value.nil? ? ENV.delete(name) : ENV[name] = value }
  end

  # --- The reported hole: a plain header that anybody can send ------------------------------------

  test "plain email header alone never logs in while IAP login is off (the default)" do
    assert_stays_anonymous do
      get new_post_url, headers: { PLAIN_HEADER => "accounts.google.com:student@example.com" }
    end
    assert_nil User.find_by(email_address: "student@example.com")
  end

  test "plain email header alone never logs in when IAP login is on" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { PLAIN_HEADER => "accounts.google.com:student@example.com" }
      end
    end
    assert_nil User.find_by(email_address: "student@example.com")
  end

  test "plain email header naming an existing user never opens a session for that user" do
    existing_user = users(:one)

    [ nil, AUDIENCE ].each do |audience|
      audience ? ENV["IAP_AUDIENCE"] = audience : ENV.delete("IAP_AUDIENCE")
      with_iap_public_keys do
        assert_stays_anonymous do
          get new_post_url, headers: { PLAIN_HEADER => existing_user.email_address }
        end
      end
    end
  end

  test "plain email header alone never logs in where the mock login is not allowed, as in production" do
    without_mock_login do
      assert_stays_anonymous do
        get new_post_url, headers: { PLAIN_HEADER => "accounts.google.com:student@example.com" }
      end
    end
  end

  # --- IAP login is opt-in ------------------------------------------------------------------------

  test "a valid signed assertion is ignored while IAP_AUDIENCE is not set" do
    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com") }
      end
    end
  end

  test "a blank IAP_AUDIENCE keeps IAP login off" do
    ENV["IAP_AUDIENCE"] = "  "

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com", aud: "  ") }
      end
    end
  end

  # --- Forged, unsigned or misdirected assertions -------------------------------------------------

  test "an unsigned assertion (alg none) does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => unsigned_jwt(email: "student@example.com") }
      end
    end
  end

  test "an assertion signed with somebody else's key does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com", key: ATTACKER_KEY) }
      end
    end
  end

  test "a garbage assertion does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => "not-a-jwt" }
      end
    end
  end

  test "an assertion for another audience does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com", aud: OTHER_AUDIENCE) }
      end
    end
  end

  test "an assertion from another issuer does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com", iss: "https://accounts.google.com") }
      end
    end
  end

  test "an expired assertion does not log in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com", exp: 10.minutes.ago) }
      end
    end
  end

  # --- The happy path: IAP is on and the assertion is genuine -------------------------------------

  test "a valid signed assertion creates the user and logs in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE

    with_iap_public_keys do
      assert_difference("User.count", 1) do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "Student@Example.com") }
      end
    end

    assert_response :success
    created_user = User.find_by(email_address: "student@example.com")
    assert_not_nil created_user
    assert_equal "iap", created_user.created_via
    assert_equal "Auto-generated as logged in from IAP allow listed users", created_user.description
    assert cookies[:session_id]
    assert_includes response.body, "Login recognized by IAP -&gt; User ##{created_user.id} (#{created_user.email_address}) just created!"
  end

  test "a valid signed assertion logs in an existing user without creating one" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    existing_user = users(:one)

    with_iap_public_keys do
      assert_no_difference("User.count") do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: existing_user.email_address) }
      end
    end

    assert_response :success
    assert cookies[:session_id]
    assert_includes response.body, "Login recognized by IAP -&gt; User ##{existing_user.id} (#{existing_user.email_address})"
  end

  test "identity comes from the signed assertion, never from the plain header next to it" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    victim = users(:two)

    with_iap_public_keys do
      get new_post_url, headers: {
        JWT_HEADER => iap_jwt(email: users(:one).email_address),
        PLAIN_HEADER => "accounts.google.com:#{victim.email_address}"
      }
    end

    assert_response :success
    assert_equal 1, users(:one).sessions.count
    assert_equal 0, victim.sessions.count
  end

  test "a signed-in IAP user keeps one session across requests" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    headers = { JWT_HEADER => iap_jwt(email: users(:one).email_address) }

    with_iap_public_keys do
      assert_difference("Session.count", 1) do
        get new_post_url, headers: headers
        get new_post_url, headers: headers
        get new_post_url, headers: headers
      end
    end
    assert_response :success
  end

  test "a verified IAP identity replaces a cookie session that belongs to somebody else" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    sign_in_as(users(:two))

    with_iap_public_keys do
      get new_post_url, headers: { JWT_HEADER => iap_jwt(email: users(:one).email_address) }
    end

    assert_response :success
    assert_includes response.body, "Login recognized by IAP -&gt; User ##{users(:one).id} (#{users(:one).email_address})"
    assert_equal 1, users(:one).sessions.count
  end

  # --- The allow-list still applies after verification --------------------------------------------

  test "a verified user outside IAP_ALLOWED_USERS is not logged in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    ENV["IAP_ALLOWED_USERS"] = "student@example.com,admin@example.com"

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "unauthorized@example.com") }
      end
    end
  end

  test "a verified user inside IAP_ALLOWED_USERS is logged in" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    ENV["IAP_ALLOWED_USERS"] = "student@example.com,admin@example.com,allowed-user@example.com"

    with_iap_public_keys do
      assert_difference("User.count", 1) do
        get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "allowed-user@example.com") }
      end
    end

    assert_response :success
    assert_not_nil User.find_by(email_address: "allowed-user@example.com")
  end

  test "the allow-list does not turn the plain header into a login" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    ENV["IAP_ALLOWED_USERS"] = "allowed-user@example.com"

    with_iap_public_keys do
      assert_stays_anonymous do
        get new_post_url, headers: { PLAIN_HEADER => "accounts.google.com:allowed-user@example.com" }
      end
    end
  end

  # --- Failures are quiet for the visitor and visible in the logs ---------------------------------

  test "a failed verification is logged at warn level without the token and the login page still works" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    forged = iap_jwt(email: "student@example.com", key: ATTACKER_KEY)

    log = capture_rails_log do
      with_iap_public_keys do
        assert_stays_anonymous { get new_post_url, headers: { JWT_HEADER => forged } }
        follow_redirect!(headers: { JWT_HEADER => forged })
      end
    end

    assert_response :success, "the normal sign-in page must still render"
    warning = log.lines.grep(/\[IAP\]/).join
    assert_match(/WARN/, warning, "a rejected assertion must leave a warning in the log")
    assert_no_match(/#{Regexp.escape(forged)}/, log, "the token must never be written to the log")
    forged.split(".").each do |segment|
      assert_not_includes log, segment, "no part of the token may be written to the log"
    end
  end

  test "a failure to fetch the IAP public keys does not raise: the request continues as anonymous" do
    ENV["IAP_AUDIENCE"] = AUDIENCE
    unreachable = Object.new
    def unreachable.current_keys = []
    def unreachable.refresh_keys = raise(SocketError, "getaddrinfo: Temporary failure in name resolution")

    log = capture_rails_log do
      stub_singleton(Google::Auth::IDTokens, :iap_key_source, unreachable) do
        assert_stays_anonymous do
          get new_post_url, headers: { JWT_HEADER => iap_jwt(email: "student@example.com") }
        end
      end
    end

    assert_match(/WARN.*\[IAP\]/, log)
  end

  # --- IAP_MOCK_EMAIL: local development and tests only -------------------------------------------

  test "IAP_MOCK_EMAIL logs in locally and shows the fake IAP warning banner" do
    ENV["IAP_MOCK_EMAIL"] = "simulated-iap-account@example.com"

    assert_difference("User.count", 1) do
      get new_post_url
    end

    assert_response :success
    assert_not_nil User.find_by(email_address: "simulated-iap-account@example.com")
    assert_includes response.body, "This is a fake IAP login based on ENV[IAP_MOCK_EMAIL]"
    assert_includes response.body, "do NOT use in prod"
  end

  # "Ignored in production" is proven in three links, so that no test has to run a whole request
  # while Rails.env is replaced. (An earlier version did: the first request of a process loads the
  # routes and with them the Action Cable configuration of whatever Rails.env says at that moment,
  # which broke unrelated tests later in the same process.)
  test "the mock login is allowed in development and test, and nowhere else" do
    allowed = %w[development test].index_with { |name| IapAuthenticatable.mock_login_allowed?(ActiveSupport::EnvironmentInquirer.new(name)) }
    refused = %w[production staging qa].index_with { |name| IapAuthenticatable.mock_login_allowed?(ActiveSupport::EnvironmentInquirer.new(name)) }

    assert_equal({ "development" => true, "test" => true }, allowed)
    assert_equal({ "production" => false, "staging" => false, "qa" => false }, refused)
  end

  test "the mock login rule reads the real Rails.env unless told otherwise" do
    assert IapAuthenticatable.mock_login_allowed?, "this suite runs in the test environment"

    # Rails.env is replaced only around this one pure call: nothing can be loaded lazily inside.
    stub_singleton(Rails, :env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert_not IapAuthenticatable.mock_login_allowed?
    end
    assert_predicate Rails.env, :test?
  end

  test "IAP_MOCK_EMAIL is ignored where the mock login is not allowed, as in production" do
    ENV["IAP_MOCK_EMAIL"] = "simulated-iap-account@example.com"

    log = capture_rails_log do
      without_mock_login do
        assert_stays_anonymous { get new_post_url }
      end
    end

    assert_nil User.find_by(email_address: "simulated-iap-account@example.com")
    assert_match(/WARN.*\[IAP\] IAP_MOCK_EMAIL is set but ignored/, log)
  end

  test "redirects to login when no IAP header is present and unauthenticated" do
    get new_post_url
    assert_redirected_to new_session_url
  end

  private

  # Runs the block and asserts that it left no trace of a login: no user, no session row,
  # no session cookie, and the visitor is sent to the normal sign-in page.
  def assert_stays_anonymous(&block)
    assert_no_difference([ "User.count", "Session.count" ], &block)
    assert_redirected_to new_session_url
    assert_nil cookies[:session_id], "no session cookie may be set"
  end

  # A token shaped like the one IAP puts in X-Goog-IAP-JWT-Assertion (ES256, issuer, audience, email).
  def iap_jwt(email:, aud: AUDIENCE, iss: IAP_ISSUER, key: IAP_KEY, exp: 5.minutes.from_now)
    JWT.encode(iap_claims(email:, aud:, iss:, exp:), key, "ES256", { "kid" => KEY_ID })
  end

  def unsigned_jwt(email:)
    JWT.encode(iap_claims(email:, aud: AUDIENCE, iss: IAP_ISSUER, exp: 5.minutes.from_now), nil, "none")
  end

  def iap_claims(email:, aud:, iss:, exp:)
    {
      "iss" => iss,
      "aud" => aud,
      "sub" => "accounts.google.com:112233445566778899",
      "email" => email,
      "iat" => 1.minute.ago.to_i,
      "exp" => exp.to_i
    }
  end

  # Gives the googleauth IAP verifier the public half of IAP_KEY instead of the keys it would
  # download from Google, so signature, issuer and audience are really checked, offline.
  def with_iap_public_keys(&block)
    public_key = OpenSSL::PKey::EC.new(IAP_KEY.public_to_pem)
    key_info = Google::Auth::IDTokens::KeyInfo.new(id: KEY_ID, key: public_key, algorithm: "ES256")
    stub_singleton(Google::Auth::IDTokens, :iap_key_source, Google::Auth::IDTokens::StaticKeySource.new(key_info), &block)
  end

  # What the app sees outside development and test, without touching Rails.env itself.
  def without_mock_login(&block)
    stub_singleton(IapAuthenticatable, :mock_login_allowed?, false, &block)
  end

  def capture_rails_log
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    logger.formatter = Logger::Formatter.new
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
