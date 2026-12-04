# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "rbconfig"
require "socket"
require "json"
require "yaml"

# Issue #242. When LANG and LC_ALL are unset or "C" (minimal containers, CI
# runners, sandboxed shells), Ruby labels what it reads from files, from
# commands and from ARGV as US-ASCII. This repository is full of emoji, and the
# first regular expression that meets one raises
# "invalid byte sequence in US-ASCII".
#
# Every test here runs a real entry point of the repository with such an
# environment and expects the same result as with a UTF-8 locale.
class WithoutUtf8LocaleTest < Minitest::Test
  REPO_ROOT = File.expand_path("..", __dir__)
  NO_UTF8_LOCALE = { "LANG" => "C", "LC_ALL" => "C", "LC_CTYPE" => nil, "LANGUAGE" => nil, "RUBYOPT" => nil }.freeze

  # Guards the other tests: if this environment did not make Ruby fall back to
  # US-ASCII, they would pass without proving anything.
  def test_this_environment_makes_ruby_read_as_us_ascii
    out, = run_without_utf8_locale(RbConfig.ruby, "-e", "print Encoding.default_external.name")
    assert_equal "US-ASCII", out
  end

  # --- bin/workshop_eval.rb ---------------------------------------------------

  # The checks in workshop/skeleton.yaml read files with a plain File.read and
  # then match them, like this one.
  def test_eval_runner_ruby_check_can_match_text_read_from_a_utf8_file
    out, err, status = run_eval_runner(
      files: { "notes.md" => "Benvenuti \u{1F35D} al workshop\n" },
      evals: [{ "id" => "rb", "type" => "ruby", "description" => "Reads a UTF-8 file",
                "code" => "raise 'no match' unless File.read('notes.md') =~ /workshop/" }]
    )

    assert_includes out, "1/1 Passed, 0 Failed", out + err
    assert_equal 0, status.exitstatus
  end

  # The output of a failed check is filtered with a regular expression before
  # it is shown. Test reports in this repository contain emoji.
  def test_eval_runner_reports_a_failed_shell_check_whose_output_has_emoji
    out, err, status = run_eval_runner(
      evals: [{ "id" => "sh", "type" => "shell", "description" => "Fails with emoji",
                "command" => "printf 'caf\\303\\251 \\342\\235\\214 broken\\n'; exit 1" }]
    )

    refute_match(/invalid byte sequence/, err)
    assert_includes out, "0/1 Passed, 1 Failed", "the runner must reach its summary: #{err}"
    assert_includes out, "caf\u00E9 \u274C broken", "the output of the failed check must be shown"
    assert_equal 1, status.exitstatus
  end

  # A failed check can print anything, also bytes that are not text at all.
  def test_eval_runner_reports_a_failed_shell_check_whose_output_is_not_valid_utf8
    out, err, status = run_eval_runner(
      evals: [{ "id" => "sh", "type" => "shell", "description" => "Fails with broken bytes",
                "command" => "printf 'before \\377\\376 after\\n'; exit 1" }]
    )

    refute_match(/invalid byte sequence/, err)
    assert_includes out, "0/1 Passed, 1 Failed", "the runner must reach its summary: #{err}"
    assert_match(/before .* after/, out)
    assert_equal 1, status.exitstatus
  end

  # --- lib/workshop_eval/invariant_checker.rb ---------------------------------

  # The checker is also used without the runner (test/test_workshop_invariants.rb
  # does), so it must not depend on what the entry point sets up. This runs the
  # real invariants of workshop/skeleton.yaml on the real repository.
  def test_invariant_checker_gives_the_same_verdicts_with_and_without_a_utf8_locale
    script = <<~RUBY
      require "yaml"
      require File.join(ARGV[0], "lib/workshop_eval/invariant_checker")
      invariants = YAML.load_file(File.join(ARGV[0], "workshop/skeleton.yaml"))["invariants"]
      checker = WorkshopEval::InvariantChecker.new(invariants: invariants, repo_root: ARGV[0])
      invariants.each do |invariant|
        result = checker.evaluate_invariant(invariant)
        puts [invariant["id"], result.passed?, result.error_message].inspect
      end
    RUBY

    Dir.mktmpdir do |dir|
      path = File.join(dir, "verdicts.rb")
      File.write(path, script)
      with_utf8, = run_without_utf8_locale(RbConfig.ruby, "-E", "UTF-8", path, REPO_ROOT)
      without, err, status = run_without_utf8_locale(RbConfig.ruby, path, REPO_ROOT)

      assert status.success?, err
      assert_includes with_utf8, "inv-persistent-gcs-storage", "the reference run must have evaluated the invariants"
      refute_match(/invalid byte sequence/, without)
      assert_equal with_utf8, without
    end
  end

  # --- bin/sync_devsite_codelab.rb --------------------------------------------

  # Runs on a copy, because the script also writes under workshop/build/.
  def test_devsite_sync_writes_the_same_file_with_and_without_a_utf8_locale
    with_utf8 = run_devsite_sync("-E", "UTF-8")
    without = run_devsite_sync

    assert_equal 0, with_utf8[:status].exitstatus, with_utf8[:err]
    assert_equal 0, without[:status].exitstatus, without[:err]
    assert_operator with_utf8[:written].bytesize, :>, 1000
    assert_equal with_utf8[:written], without[:written]
  end

  # --- bin/workshop_diagnostics.rb --------------------------------------------

  # .env is written by the attendee: a name or a password with an accent is enough.
  def test_diagnostics_read_a_dotenv_that_has_non_ascii_text
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, ".env"), "GOOGLE_CLOUD_ACCOUNT=student@example.com\nGOOGLE_CLOUD_PROJECT=dummy\nAPP_ADMIN_PASSWORD=\"Z\u00FCrich-2026\"\n")
      out, err, = run_without_utf8_locale(RbConfig.ruby, File.join(REPO_ROOT, "bin", "workshop_diagnostics.rb"),
                                         env: fake_gcloud_and_node(dir), chdir: dir)

      refute_match(/invalid byte sequence|incompatible character encodings/, out + err)
      assert_includes out, ".env file found and parsed (3 vars)"
    end
  end

  # --- bin/cloud_run_status.sh ------------------------------------------------

  # The dashboard is printed by an inline `ruby -e` script that contains emoji,
  # from JSON that contains emoji. No Google Cloud: /status.json is served here.
  def test_cloud_run_status_prints_the_dashboard_without_a_utf8_locale
    skip "curl is not installed" unless system("curl --version > /dev/null 2>&1")

    payload = {
      "system" => { "app_version" => "9.8.7", "rails_version" => "8.1", "ruby_version" => "3.4", "posts_count" => 4, "admin_users_count" => 2 },
      "workshop_step" => { "number" => 6, "description" => "Cloud SQL \u{1F418} and sidecars" },
      "run_env" => { "badge" => "\u{1F680} Runtime", "details" => "Cloud Run" },
      "jobs" => { "pending_count" => 1, "failed_count" => 0 }
    }.to_json

    with_status_server(payload) do |url|
      Dir.mktmpdir do |dir| # a directory with no .env and no iac/, so nothing else is consulted
        out, err, status = run_without_utf8_locale(File.join(REPO_ROOT, "bin", "cloud_run_status.sh"), url, chdir: dir)

        assert status.success?, "exit #{status.exitstatus}: #{err}#{out}"
        assert_includes out, "Cloud Run Live Status"
        assert_includes out, "v9.8.7"
        assert_includes out, "Step 6"
        assert_includes out, "Cloud SQL \u{1F418} and sidecars"
        assert_includes out, "\u{1F680} Runtime"
      end
    end
  end

  private

  # Output is compared as UTF-8 whatever locale the test itself runs with.
  def run_without_utf8_locale(*command, env: {}, **options)
    out, err, status = Open3.capture3(NO_UTF8_LOCALE.merge(env), *command, **options)
    [out.force_encoding(Encoding::UTF_8).scrub, err.force_encoding(Encoding::UTF_8).scrub, status]
  end

  def run_eval_runner(evals:, files: {})
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      FileUtils.mkdir_p(File.join(dir, "workshop"))
      FileUtils.cp(File.join(REPO_ROOT, "bin", "workshop_eval.rb"), File.join(dir, "bin"))
      FileUtils.cp_r(File.join(REPO_ROOT, "lib"), dir)
      files.each { |name, content| File.binwrite(File.join(dir, name), content) }
      skeleton = { "steps" => [{ "number" => 1, "title" => "Synthetic", "evals" => evals }] }
      File.binwrite(File.join(dir, "workshop", "skeleton.yaml"), skeleton.to_yaml)

      run_without_utf8_locale(RbConfig.ruby, File.join(dir, "bin", "workshop_eval.rb"), "1")
    end
  end

  def run_devsite_sync(*ruby_options)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      FileUtils.mkdir_p(File.join(dir, "workshop"))
      FileUtils.cp(File.join(REPO_ROOT, "bin", "sync_devsite_codelab.rb"), File.join(dir, "bin"))
      %w[CODELAB.md CODELAB_VERSION].each { |name| FileUtils.cp(File.join(REPO_ROOT, "workshop", name), File.join(dir, "workshop")) }

      _out, err, status = run_without_utf8_locale(RbConfig.ruby, *ruby_options, File.join(dir, "bin", "sync_devsite_codelab.rb"),
                                                  env: { "DEVSITE_CODELAB_PATH" => "" })
      target = File.join(dir, "workshop", "build", "devsite", "index.lab.md")
      { status: status, err: err, written: File.exist?(target) ? File.binread(target) : "" }
    end
  end

  # Same stand-ins as test/test_workshop_diagnostics.rb: the diagnostics must not reach a real gcloud.
  def fake_gcloud_and_node(dir)
    bin_dir = File.join(dir, "fakebin")
    FileUtils.mkdir_p(bin_dir)
    File.write(File.join(bin_dir, "gcloud"), <<~SH)
      #!/bin/sh
      case "$*" in
        "auth list"*) echo "student@example.com" ;;
        "beta billing projects describe"*) echo True ;;
        "auth application-default print-access-token"*) echo token ;;
        "projects describe"*) echo 123456789 ;;
        "projects get-iam-policy"*) echo "roles/editor" ;;
        "storage "*) exit 1 ;;
        *) ;;
      esac
    SH
    File.write(File.join(bin_dir, "node"), "#!/bin/sh\nexit 0\n")
    FileUtils.chmod(0o755, [File.join(bin_dir, "gcloud"), File.join(bin_dir, "node")])
    { "PATH" => "#{bin_dir}:#{ENV['PATH']}" }
  end

  # A one-purpose HTTP server on localhost: any request gets the payload.
  def with_status_server(payload)
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      loop do
        client = server.accept
        nil while (line = client.gets) && line != "\r\n"
        client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n"
        client.write payload
        client.close
      end
    rescue IOError, Errno::EBADF
      nil
    end
    yield "http://127.0.0.1:#{server.addr[1]}"
  ensure
    server&.close
    thread&.join(2)
  end
end
