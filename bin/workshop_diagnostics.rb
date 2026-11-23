#!/usr/bin/env ruby
# frozen_string_literal: true

# .env is written by the attendee and gcloud prints what it likes: read both as
# UTF-8 also when the locale is not (LANG unset or "C"), where one accented
# letter in .env would otherwise stop this script with "invalid byte sequence
# in US-ASCII". Same two lines as bin/workshop_eval.rb.
Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = Encoding::UTF_8

# bin/workshop_diagnostics.rb
# Diagnostics Suite for the Rails 8 on GCP Workshop (Issue #24)
# Run via: just workshop-test

require "open3"
require "fileutils"

class String
  def red; "\e[31m#{self}\e[0m"; end
  def green; "\e[32m#{self}\e[0m"; end
  def yellow; "\e[33m#{self}\e[0m"; end
  def blue; "\e[34m#{self}\e[0m"; end
  def cyan; "\e[36m#{self}\e[0m"; end
  def bold; "\e[1m#{self}\e[0m"; end
end

puts "\n🦖 =========================================================".cyan
puts "   RAILS 8 ON GCP WORKSHOP DIAGNOSTICS SUITE (`just workshop-test`)".cyan.bold
puts "=========================================================\n".cyan

errors_count = 0
warnings_count = 0

# 1. Load .env if present
env_file = File.exist?(".env") ? File.expand_path(".env") : File.expand_path("../.env", __dir__)
env_vars = {}
if File.exist?(env_file)
  File.readlines(env_file).each do |line|
    line = line.strip
    next if line.empty? || line.start_with?("#")
    k, v = line.split("=", 2)
    env_vars[k.strip] = v.to_s.strip.gsub(/\A["']|["']\Z/, "") if k
  end
  puts "📄 [ENV] .env file found and parsed (#{env_vars.keys.count} vars)".green

  # Strict Anti-Legacy Check: PROJECT_ID and GCP_PROJECT_ID are forbidden, must use GOOGLE_CLOUD_PROJECT
  if env_vars.key?("PROJECT_ID") || env_vars.key?("GCP_PROJECT_ID")
    bad_key = env_vars.key?("GCP_PROJECT_ID") ? "GCP_PROJECT_ID" : "PROJECT_ID"
    puts "❌ [ERROR] Found deprecated variable '#{bad_key}' in #{env_file}!".red
    puts "   👉 Nei nuovi standard di Google Cloud / Terraform / Pulumi, '#{bad_key}' è deprecato."
    puts "   👉 Rinomina '#{bad_key}' in 'GOOGLE_CLOUD_PROJECT' nel tuo file .env!"
    errors_count += 1
  end

  # Strict Anti-Legacy Check: GCP_REGION is forbidden, must use GOOGLE_CLOUD_REGION
  if env_vars.key?("GCP_REGION")
    puts "❌ [ERROR] Found deprecated variable 'GCP_REGION' in #{env_file}!".red
    puts "   👉 Lo standard ufficiale Google Cloud è 'GOOGLE_CLOUD_REGION'."
    puts "   👉 Rinomina 'GCP_REGION' in 'GOOGLE_CLOUD_REGION' nel tuo file .env!"
    errors_count += 1
  end

  # Strict Anti-Legacy Check: GCLOUD_USER and GCP_EMAIL are forbidden, must use GOOGLE_CLOUD_ACCOUNT
  if env_vars.key?("GCLOUD_USER") || env_vars.key?("GCP_EMAIL")
    bad_email_key = env_vars.key?("GCP_EMAIL") ? "GCP_EMAIL" : "GCLOUD_USER"
    puts "❌ [ERROR] Found deprecated variable '#{bad_email_key}' in #{env_file}!".red
    puts "   👉 '#{bad_email_key}' è deprecato. Lo standard ufficiale è 'GOOGLE_CLOUD_ACCOUNT'."
    puts "   👉 Rinomina '#{bad_email_key}' in 'GOOGLE_CLOUD_ACCOUNT' nel tuo file .env!"
    errors_count += 1
  end

  # Strict Constitutional Check (§11): GEMINI_API_KEY is forbidden; use Vertex AI ADC
  if env_vars.key?("GEMINI_API_KEY")
    puts "❌ [ERROR] Found banned variable 'GEMINI_API_KEY' in #{env_file}!".red
    puts "   👉 Per Constitution §11, static Gemini API keys are strictly prohibited."
    puts "   👉 Remove 'GEMINI_API_KEY' from .env and authenticate via Vertex AI ADC (`GOOGLE_CLOUD_PROJECT`)."
    errors_count += 1
  end
else
  puts "⚠️  [ENV] No .env file found at repository root!".yellow
  puts "   👉 Please run: cp .env.dist .env && vim .env"
  warnings_count += 1
end

puts "\n--- 👤 1. Checking Google Cloud & Admin Identity (GOOGLE_CLOUD_ACCOUNT) ---".bold
# GOOGLE_CLOUD_ACCOUNT is primary for billing, terraform, IAM, ADC, and IAP; ADMIN_EMAIL defaults to it.
gcp_account = env_vars["GOOGLE_CLOUD_ACCOUNT"] || env_vars["GOOGLE_CLOUD_EMAIL"] ||
              ENV["GOOGLE_CLOUD_ACCOUNT"] || ENV["GOOGLE_CLOUD_EMAIL"]
admin_email = env_vars["ADMIN_EMAIL"] || ENV["ADMIN_EMAIL"]

# Auto-discover GCP account from gcloud if omitted in .env
active_gcloud_account = `gcloud auth list --filter=status:ACTIVE --format="value(account)" 2>/dev/null`.strip
if gcp_account.to_s.strip.empty? || gcp_account == "your-personal-email@gmail.com" || gcp_account == "your-email@gmail.com"
  if !active_gcloud_account.empty?
    gcp_account = active_gcloud_account
    puts "ℹ️  GOOGLE_CLOUD_ACCOUNT not customized in .env; detected active account from gcloud: #{gcp_account}".blue
  else
    puts "❌ [ERROR] GOOGLE_CLOUD_ACCOUNT is missing or placeholder in .env and gcloud has no active logged-in account!".red
    puts "   👉 Un account Google valido è OBBLIGATORIO per: risorse billable, Terraform e IAM/IAP."
    puts "   👉 Set GOOGLE_CLOUD_ACCOUNT=\"yourname@gmail.com\" in .env or run: gcloud auth login"
    errors_count += 1
  end
else
  puts "✅ GOOGLE_CLOUD_ACCOUNT configured: #{gcp_account}".green
end

# Admin email resolution: defaults strictly to GOOGLE_CLOUD_ACCOUNT
effective_admin = admin_email.to_s.strip.empty? ? gcp_account : admin_email
if effective_admin.to_s.strip.empty?
  puts "❌ [ERROR] ADMIN_EMAIL could not be resolved from GOOGLE_CLOUD_ACCOUNT or .env!".red
  errors_count += 1
else
  puts "✅ Blog Admin User defaults to: #{effective_admin}".green
end

# Mandatory Warning: Non-Google/Gmail account
if !gcp_account.to_s.strip.empty?
  unless gcp_account.end_with?("@gmail.com") || gcp_account.end_with?("@google.com")
    puts "⚠️  [WARNING] GOOGLE_CLOUD_ACCOUNT (#{gcp_account}) is not a @gmail.com or @google.com address!".yellow
    puts "   Attenzione: Se usi un account non Google/Gmail ti apri a problemi critici con GCP:"
    puts "   - Attivazione e linking account di fatturazione (Billable resources)"
    puts "   - Esecuzione di `terraform apply` (IAM policy bindings per user:email)"
    puts "   - Zero-Trust Identity-Aware Proxy (IAP) e matching utente."
    warnings_count += 1
  else
    puts "✅ Google Account verified: #{gcp_account} (Ready for Billing, Terraform, IAM & IAP)".green
  end
end

# Warning if someone explicitly overrode ADMIN_EMAIL to be different
if !admin_email.to_s.strip.empty? && !gcp_account.to_s.strip.empty? && admin_email.strip.downcase != gcp_account.strip.downcase
  puts "⚠️  [WARNING] ADMIN_EMAIL (#{admin_email}) and GOOGLE_CLOUD_ACCOUNT (#{gcp_account}) differ!".yellow
  puts "   Se usi 2 email diverse puoi avere problemi con Mailpit, single sign-on IAP e matching utente."
  warnings_count += 1
end

puts "\n--- ☁️  2. Checking Google Cloud Project & Billing ---".bold
project_id = env_vars["GOOGLE_CLOUD_PROJECT"] || ENV["GOOGLE_CLOUD_PROJECT"]
if project_id.to_s.strip.empty? || project_id == "your-gcp-project-id"
  # Attempt to fetch from gcloud
  project_id = `gcloud config get-value project 2>/dev/null`.strip
end

if project_id.empty? || project_id == "(unset)"
  puts "❌ [ERROR] Google Cloud Project ID is not set in .env or gcloud!".red
  puts "   👉 Set GOOGLE_CLOUD_PROJECT in .env or run: gcloud config set project <PROJECT_ID>"
  errors_count += 1
else
  puts "✅ Active GCP Project ID: #{project_id}".green

  # Check gcloud configuration, authentication & multi-account support
  active_config = `gcloud config configurations list --filter=IS_ACTIVE=true --format="value(name)" 2>/dev/null`.strip
  credentialed_accounts = `gcloud auth list --format="value(account)" 2>/dev/null`.strip.split("\n").map(&:strip).reject(&:empty?)
  active_account = `gcloud auth list --filter=status:ACTIVE --format="value(account)" 2>/dev/null`.strip

  if active_config.empty?
    puts "ℹ️  Active gcloud configuration: default".cyan
  else
    puts "ℹ️  Active gcloud configuration: #{active_config}".cyan
  end

  if credentialed_accounts.empty?
    puts "❌ [ERROR] No gcloud accounts logged in!".red
    puts "   👉 Run: gcloud auth login"
    errors_count += 1
  else
    puts "✅ gcloud logged in as: #{active_account}".green
    if credentialed_accounts.size > 1
      puts "ℹ️  Multi-login detected: #{credentialed_accounts.size} accounts available (#{credentialed_accounts.join(', ')})".cyan
    end

    # If GOOGLE_CLOUD_ACCOUNT is specified in .env, verify it matches active or is in credentialed list
    if !gcp_account.to_s.strip.empty?
      if active_account.downcase != gcp_account.downcase
        if credentialed_accounts.map(&:downcase).include?(gcp_account.downcase)
          puts "⚠️  [WARNING] gcloud active account is '#{active_account}', but .env specifies '#{gcp_account}'!".yellow
          puts "   👉 To switch active gcloud account, run:"
          puts "      gcloud config set account #{gcp_account}"
          warnings_count += 1
        else
          puts "❌ [ERROR] .env specifies GOOGLE_CLOUD_ACCOUNT='#{gcp_account}', but it is NOT logged in via gcloud!".red
          puts "   Available accounts: #{credentialed_accounts.join(', ')}"
          puts "   👉 Run: gcloud auth login #{gcp_account}"
          errors_count += 1
        end
      end
    end
  end

  # Build standard flags for scoped gcloud execution
  gcloud_scoped_flags = []
  gcloud_scoped_flags << "--account=#{gcp_account}" if !gcp_account.to_s.strip.empty? && credentialed_accounts.map(&:downcase).include?(gcp_account.downcase)
  gcloud_scoped_flags << "--billing-project=#{project_id}" if !project_id.to_s.strip.empty?
  gcloud_flags_str = gcloud_scoped_flags.join(" ")

  # Check Billing Enabled (MANDATORY GATE!)
  print "   🔍 Verifying GCP Billing status... "
  billing_cmd = "gcloud beta billing projects describe #{project_id} #{gcloud_flags_str} --format='value(billingEnabled)'"
  billing_enabled, billing_err, status = Open3.capture3(billing_cmd)
  billing_status = billing_enabled.strip.downcase

  if status.success? && billing_status == "true"
    puts "ACTIVE (Billing is linked!)".green
  elsif billing_err.include?("cloudbilling.googleapis.com") || billing_err.include?("API [cloudbilling.googleapis.com] not enabled")
    puts "API DISABLED".yellow
    puts "⚠️  [WARNING] 'cloudbilling.googleapis.com' API is not enabled on project '#{project_id}'!".yellow
    puts "   👉 Run this command to enable it:"
    puts "      gcloud services enable cloudbilling.googleapis.com --project=#{project_id}"
    warnings_count += 1
  else
    puts "INACTIVE or ACCESS DENIED".red
    puts "❌ [ERROR] GCP Billing is NOT enabled on project '#{project_id}'!".red
    puts "   Terraform and Cloud SQL will fail immediately with BillingNotEnabled."
    puts "   👉 Link a billing account or redeem workshop credits here:"
    puts "      https://console.cloud.google.com/billing/linkedaccount?project=#{project_id}"
    errors_count += 1
  end

  # Check Application Default Credentials (ADC for Vertex AI)
  print "   🔍 Checking Application Default Credentials (ADC for Vertex AI)... "
  _token, _err, adc_status = Open3.capture3("gcloud auth application-default print-access-token 2>/dev/null")
  if adc_status.success?
    puts "VALID (Vertex AI ready via ADC)".green
  else
    puts "MISSING".yellow
    puts "⚠️  [WARNING] ADC credentials not found or expired!".yellow
    puts "   👉 Run: gcloud auth application-default login"
    warnings_count += 1
  end

  # Check the service account `gcloud run deploy --source` builds with.
  # Modern GCP projects enforce least privilege on the Default Compute SA, so the
  # first source deploy dies with PERMISSION_DENIED long after this suite said OK.
  print "   🔍 Checking Default Compute SA can run `gcloud run deploy --source`... "
  project_number, _err, num_status = Open3.capture3(
    "gcloud projects describe #{project_id} --format='value(projectNumber)' 2>/dev/null"
  )
  project_number = project_number.to_s.strip
  if !num_status.success? || project_number.empty?
    puts "SKIPPED (project number unavailable)".yellow
  else
    compute_sa = "#{project_number}-compute@developer.gserviceaccount.com"
    roles, _err, roles_status = Open3.capture3(
      "gcloud projects get-iam-policy #{project_id} --flatten='bindings[].members' " \
      "--filter='bindings.members:#{compute_sa}' --format='value(bindings.role)' 2>/dev/null"
    )
    granted = roles.to_s.split("\n").map(&:strip)
    sufficient = granted.include?("roles/editor") ||
                 granted.include?("roles/cloudbuild.builds.builder")

    if !roles_status.success?
      puts "SKIPPED (cannot read IAM policy)".yellow
    elsif sufficient
      puts "OK (#{granted.include?('roles/editor') ? 'roles/editor' : 'roles/cloudbuild.builds.builder'})".green
    else
      # Terraform (iac/cicd.tf) grants these roles in Step 1 §2, AFTER this check runs.
      # The dev bucket is also created by Terraform, so it tells us whether apply happened.
      _bout, _berr, tf_status = Open3.capture3(
        "gcloud storage buckets describe gs://#{project_id}-activestorage-dev #{gcloud_flags_str} 2>/dev/null"
      )
      if tf_status.success?
        puts "INSUFFICIENT".red
        puts "⚠️  [WARNING] #{compute_sa} lacks the roles Cloud Build needs.".yellow
        puts "   Step 3's `gcloud run deploy --source .` will fail with PERMISSION_DENIED."
        puts "   👉 Run: just project-status   (grants storage.admin, logging.logWriter,"
        puts "                                  artifactregistry.writer, cloudbuild.builds.builder)"
        warnings_count += 1
      else
        puts "NOT YET GRANTED".cyan
        puts "ℹ️  #{compute_sa} has no Cloud Build roles yet (normal before Step 1 terraform apply)".cyan
        puts "   `just terraform-apply` grants them declaratively; no manual action needed now."
      end
    end
  end
end

puts "\n--- 🔑 3. Checking Rails Secrets & Keys ---".bold
require_relative "ensure_workshop_credentials"
begin
  canonical_root = File.expand_path("..", __dir__)
  pwd_expanded = File.expand_path(Dir.pwd)
  repo_root_dir = if pwd_expanded == canonical_root || pwd_expanded.start_with?("#{canonical_root}/")
                    canonical_root
                  else
                    pwd_expanded
                  end
  if Dir.exist?(File.join(repo_root_dir, "blog", "config"))
    cred_check = WorkshopCredentialsManager.check(repo_root: repo_root_dir)
    if cred_check[:status] == :ok
      puts "✅ config/master.key and config/credentials.yml.enc verified and cryptographically paired!".green
    elsif cred_check[:is_sample_app_md5] || !File.exist?(File.join(repo_root_dir, "blog/config/credentials.yml.enc"))
      creds_result = WorkshopCredentialsManager.ensure!(
        repo_root: repo_root_dir,
        sync_gcp: true
      ) do |msg|
        puts "   #{msg}".cyan
      end
      if [:ok, :regenerated, :restored_key_only].include?(creds_result[:status])
        puts "✅ config/master.key and config/credentials.yml.enc bootstrapped and cryptographically paired!".green
      end
    else
      # Custom credentials.yml.enc exists (Computer 2 scenario): try restoring key from GCP without overwriting credentials.yml.enc
      gcp_key = WorkshopCredentialsManager.fetch_gcp_secret_key
      if gcp_key && WorkshopCredentialsManager.can_decrypt_credentials?(gcp_key, File.join(repo_root_dir, "blog/config/credentials.yml.enc"))
        WorkshopCredentialsManager.ensure!(repo_root: repo_root_dir, sync_gcp: true) do |msg|
          puts "   #{msg}".cyan
        end
        puts "✅ Restored config/master.key from GCP Secret Manager matching custom credentials.yml.enc!".green
      else
        puts "⚠️  [WARNING] Custom credentials.yml.enc detected but local config/master.key is missing or mismatched.".yellow
        puts "   👉 Run `ruby bin/ensure_workshop_credentials.rb --sync-gcp` to restore or regenerate credentials."
        warnings_count += 1
      end
    end
  end
rescue => e
  puts "⚠️  [WARNING] Could not verify Rails credentials: #{e.message}".yellow
  warnings_count += 1
end

puts "\n--- 🐤 4. Checking Storage & Canary Asset ---".bold
local_canary = File.expand_path("../blog/app/assets/images/gcs_dev_image.jpg", __dir__)
if File.exist?(local_canary)
  puts "✅ Local canary asset present on disk: blog/app/assets/images/gcs_dev_image.jpg".green
else
  puts "⚠️  [WARNING] Local canary asset blog/app/assets/images/gcs_dev_image.jpg is missing!".yellow
  warnings_count += 1
end

if project_id && !project_id.empty? && project_id != "(unset)"
  bucket_dev = "#{project_id}-activestorage-dev"
  bucket_prod = "#{project_id}-activestorage-prod"
  storage_flags = gcloud_flags_str || ""
  _out, _err, b_status = Open3.capture3("gcloud storage buckets describe gs://#{bucket_dev} #{storage_flags} 2>/dev/null")
  if b_status.success?
    puts "✅ GCS Bucket gs://#{bucket_dev} exists".green
    # Check canary
    canary_path = "gs://#{bucket_dev}/seeds/gcs_dev_image.jpg"
    _cout, _cerr, c_status = Open3.capture3("gcloud storage ls #{canary_path} #{storage_flags} 2>/dev/null")
    if c_status.success?
      puts "✅ Canary image found on GCS: #{canary_path}".green
    else
      puts "ℹ️  Canary image not yet uploaded to GCS (normal before Step 1 terraform apply)".cyan
    end
  else
    puts "ℹ️  GCS Bucket gs://#{bucket_dev} not yet created (normal before Step 1 terraform apply)".cyan
  end

  _pout, _perr, p_status = Open3.capture3("gcloud storage buckets describe gs://#{bucket_prod} #{storage_flags} 2>/dev/null")
  if p_status.success?
    puts "✅ GCS Bucket gs://#{bucket_prod} exists".green
  else
    puts "ℹ️  GCS Bucket gs://#{bucket_prod} not yet created (normal before Step 1 terraform apply)".cyan
  end
end

puts "\n--- 📸 4b. Declarative Screenshots Verification ---".bold
skeleton_yaml = File.expand_path("../workshop/skeleton.yaml", __dir__)
if File.exist?(skeleton_yaml)
  runner_path = File.expand_path("../workshop/screenshots/runner.js", __dir__)
  if File.exist?(runner_path)
    begin
      stdout, stderr, status = Open3.capture3("node", runner_path, "--dry-run")
      if status.success?
        puts "✅ Declarative screenshot specs and scripts verified".green
      else
        puts "❌ Screenshot verification failed:\n#{stderr}".red
        errors_count += 1
      end
    rescue Errno::ENOENT
      puts "⚠️  [WARNING] `node` CLI not found in PATH — skipping Playwright screenshot dry-run (optional for Rails workshop)".yellow
      warnings_count += 1
    end
  else
    puts "⚠️  workshop/screenshots/runner.js not found".yellow
    warnings_count += 1
  end
end

puts "\n--- 🤖 4c. Antigravity Permission Rules Check ---".bold
gemini_dir = ENV["GEMINI_CONFIG_DIR"] || File.expand_path("~/.gemini")
agy_config_files = [
  File.join(gemini_dir, "config/config.json"),
  File.join(gemini_dir, "antigravity-cli/settings.json")
] + Dir.glob(File.join(gemini_dir, "config/projects/*.json"))

unsandboxed_hits = []
agy_config_files.each do |cfg_path|
  next unless File.exist?(cfg_path)
  content = File.read(cfg_path, encoding: "utf-8") rescue ""
  count = content.scan(/"unsandboxed\(/).size
  unsandboxed_hits << [cfg_path, count] if count > 0
end

if unsandboxed_hits.empty?
  puts "✅ Antigravity permission rules valid (zero deprecated 'unsandboxed(...)' rules)".green
else
  total_bad = unsandboxed_hits.sum { |_, c| c }
  puts "❌ [ERROR] Found #{total_bad} deprecated 'unsandboxed(...)' permission rule(s) in Antigravity config!".red
  unsandboxed_hits.each do |path, c|
    puts "   - #{path} (#{c} rule(s))"
  end
  puts "   👉 Fix: replace \"unsandboxed(\" with \"command(\" in the file(s) above, or use /permissions in agy."
  errors_count += 1
end

puts "\n--- 🧭 5. Current Architectural State Telemetry ---".bold
storage_yml = File.expand_path("../blog/config/storage.yml", __dir__)
database_yml = File.expand_path("../blog/config/database.yml", __dir__)

is_gcs = false
if File.exist?(storage_yml)
  content = File.read(storage_yml)
  is_gcs = content.include?("service: GCS") && !content.include?("# service: GCS")
end

is_cloud_sql = false
if File.exist?(database_yml)
  content = File.read(database_yml)
  is_cloud_sql = content.include?("adapter: postgresql") || content.include?("5432")
end

if is_cloud_sql && is_gcs
  puts "Current State: [🔋 CLOUD SQL PERSISTENT] [☁️ GCS SIGNED] (Stage 3: Enterprise Gold Standard)".green.bold
elsif is_gcs
  puts "Current State: [🪫 EPHEMERAL DB] [☁️ GCS SIGNED] (Stage 2: Hybrid Storage Uplift)".yellow.bold
else
  puts "Current State: [🪫 EPHEMERAL DB] [🪣 LOCAL STORAGE] (Stage 1 / Localhost Baseline)".cyan.bold
end

puts "\n=========================================================".cyan
if errors_count > 0
  puts "❌ Diagnostics finished with #{errors_count} error(s) and #{warnings_count} warning(s).".red.bold
  puts "👉 Please resolve the blocking errors above before running Terraform or deploying.\n"
  exit 1
elsif warnings_count > 0
  puts "⚠️  Diagnostics finished with #{warnings_count} warning(s). Environment is mostly ready!".yellow.bold
  puts "👉 You can safely proceed to Step 1.\n"
  exit 0
else
  puts "✨ ALL CHECKS PASSED! Your workshop environment is in pristine shape. 🚀".green.bold
  puts "👉 You are 100% ready for the Rails 8 on GCP Workshop!\n"
  exit 0
end
