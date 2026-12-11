set dotenv-load := true
export PATH := env_var_or_default("HOME", "/root") + "/.rbenv/shims:" + env_var_or_default("HOME", "/root") + "/.nvm/versions/node/v24.0.0/bin:" + env_var_or_default("PATH", "/usr/bin:/bin")
export RBENV_VERSION := "3.4.5"

# default recipe
default:
    @just --list

# show open issues via gh
status:
    gh issue list --state open

# install dependencies
install:
    cd blog && just install

# run the local development server
dev:
    cd blog && just dev

# start the local docker compose stack
compose-up:
    cd blog && just compose-up

# stop the local docker compose stack
compose-down:
    cd blog && just compose-down

# view docker compose logs
compose-logs:
    cd blog && just compose-logs

# run all tests (Rails app test suite + Codelab/Docker/IaC/Visualizer/Diagnostics/Stress contract tests)
test:
    cd blog && just test
    ruby test/test_codelab_sync_and_contracts.rb
    ruby test/test_docker_compose_contracts.rb
    ruby test/test_iac_codelab_contracts.rb
    ruby test/test_workshop_diagnostics.rb
    ruby test/test_workshop_invariants.rb
    ruby test/test_workshop_time_machine.rb
    ruby test/test_workshop_visualizer.rb
    ruby test/test_stress_and_automated_friction_log.rb
    ruby test/test_without_utf8_locale.rb

# run automated friction-log simulations & multi-surface stress tests (Steps 0..8)
test-stress:
    ruby test/test_stress_and_automated_friction_log.rb

# autopush: run tests and push to origin main (GitHub Actions builds static pages on CI)
autopush:
    just test
    git push origin main

# run the workshop codelab visualizer server (serves /, /constitution, /skeleton, /a2ui)
workshop-dev *flags:
    ruby workshop/visualizer/server.rb {{ flags }}

# run the Marp presentation slides server (default port: 8082)
slides port="8082":
    @echo "Serving Marp slides on http://localhost:{{port}} (EN: /antigravity.en.md | IT: /antigravity.it.md | Why-Different: /why-different.md | Rubyists: /rubyists.en.md)"
    @if command -v marp >/dev/null 2>&1; then \
        PORT={{port}} marp --server slides --html; \
    else \
        PORT={{port}} npx -y @marp-team/marp-cli --server slides --html; \
    fi

# run the Antigravity-centric kickoff slide deck server (EN & IT)
slides-antigravity port="8082":
    @echo "🚀 Launching Antigravity Kickoff Decks:"
    @echo "   🇬🇧 EN (Wednesday Build Hour): http://localhost:{{port}}/antigravity.en.md"
    @echo "   🇮🇹 IT (Workshop Italiano):    http://localhost:{{port}}/antigravity.it.md"
    @just slides {{port}}

alias slides-agy := slides-antigravity

# run the "Why is this workshop different?" showcase deck (alias: slides-why-different)
slides2 port="8083":
    @echo "🚀 Launching 'Why is this workshop different?' deck at http://localhost:{{port}}/why-different.md"
    @if command -v marp >/dev/null 2>&1; then \
        PORT={{port}} marp --server slides --html; \
    else \
        PORT={{port}} npx -y @marp-team/marp-cli --server slides --html; \
    fi

alias slides-why-different := slides2

# build static HTML slides into slides/dist/
build-slides:
    @mkdir -p slides/dist
    @if command -v marp >/dev/null 2>&1; then \
        marp slides/index.md -o slides/dist/index.html --html; \
        marp slides/antigravity.en.md -o slides/dist/antigravity.en.html --html; \
        marp slides/antigravity.it.md -o slides/dist/antigravity.it.html --html; \
        marp slides/why-different.md -o slides/dist/why-different.html --html; \
        marp slides/rubyists.en.md -o slides/dist/rubyists.en.html --html; \
    else \
        npx -y @marp-team/marp-cli slides/index.md -o slides/dist/index.html --html; \
        npx -y @marp-team/marp-cli slides/antigravity.en.md -o slides/dist/antigravity.en.html --html; \
        npx -y @marp-team/marp-cli slides/antigravity.it.md -o slides/dist/antigravity.it.html --html; \
        npx -y @marp-team/marp-cli slides/why-different.md -o slides/dist/why-different.html --html; \
        npx -y @marp-team/marp-cli slides/rubyists.en.md -o slides/dist/rubyists.en.html --html; \
    fi


# run visual and structural unit tests on Marp slides
test-slides:
    ruby test/test_slides.rb

# run unit and routing tests on Codelab Visualizer server (Sinatra)
test-visualizer:
    ruby test/test_workshop_visualizer.rb

# lint the justfile itself (keeps every recipe parseable on distro-shipped `just`)
test-justfile:
    ruby test/test_justfile.rb

# generate canonical GCP architecture diagram (assets/arch_diagram.png)
diagram:
    cd diagrams && UV_INDEX_URL="https://pypi.org/simple" uv run python generate_diagrams.py --canonical

# generate progressive workshop architecture evolution frames and GIF (assets/arch_evolution.gif)
diagram-evolution:
    cd diagrams && UV_INDEX_URL="https://pypi.org/simple" uv run python generate_diagrams.py --evolution

# generate both canonical GCP architecture diagram and evolution GIF
diagrams:
    cd diagrams && UV_INDEX_URL="https://pypi.org/simple" uv run python generate_diagrams.py --all

# run automated tests on architecture diagrams
test-diagrams:
    ruby test/test_architecture_diagram.rb

# generate Nano Banana AI architecture diagrams (variant="flat" or "isometric")
nanobanana variant="flat":
    #!/usr/bin/env bash
    PROMPT_FILE="diagrams/prompts/flat_vector.txt"
    if [ "{{variant}}" = "isometric" ]; then
        PROMPT_FILE="diagrams/prompts/isometric_3d.txt"
    fi
    UV_INDEX_URL="https://pypi.org/simple" NANOBANANA_OUTPUT_FOLDER="assets" uv run /usr/local/google/home/ricc/.gemini/config/skills/nano-banana-ricc/scripts/generate_image.py --prompt "$$(cat $$PROMPT_FILE)" --filename "nanobanana_arch_{{variant}}.png" --resolution 2K

# capture declarative screenshots idempotently (skips already existing screenshots)
screenshots filter="" *flags="":
    node workshop/screenshots/runner.js {{filter}} {{flags}}

alias screenshot := screenshots

# force re-capture declarative screenshots (overwrites existing screenshots)
screenshots-force filter="" *flags="":
    node workshop/screenshots/runner.js {{filter}} --force {{flags}}

alias screenshot-force := screenshots-force

# legacy alias for backwards compatibility
generate-screenshots filter="" *flags="":
    node workshop/screenshots/runner.js {{filter}} {{flags}}

# test and validate all declarative screenshot declarations and scripts without needing server
test-screenshots:
    node workshop/screenshots/runner.js --dry-run
    ruby test/test_workshop_screenshots.rb

# run the workshop pre-flight diagnostics suite (validates Gmail identity, GCP billing, ADC, keys, canary asset)
workshop-test:
    @./bin/workshop_diagnostics.rb

# alias for workshop-test
workshop-check:
    @just workshop-test

# estimate live GCP incurred costs and remaining $5 GDP credits
billing-estimate hours="6.0":
    @./bin/rails8app-billing --hours {{hours}}

# alias for billing-estimate
billing hours="6.0":
    @just billing-estimate {{hours}}




# show project status
project-status:
    cd iac && ./check_gcp_setup.sh
    cd blog && echo "\n=== 5️⃣ Checking DB Posts ===" && bundle exec rails runner 'puts "  📊 Posts in DB: #{Post.count rescue "No DB/Posts yet"}"' || true

# check the live status of the Cloud Run deployment (infers URL from Terraform or gcloud)
cloud-run-status url="":
    @./bin/cloud_run_status.sh {{url}}

# seed the database using admin email from .env
seed:
    cd blog && just seed

# configure gcloud CLI with project, region, and account from .env
gcloud-config:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -f .env ]; then
        set -a && . ./.env && set +a
    fi
    CONFIG_NAME="${GCLOUD_CONFIG:-fl100-rails8}"
    PROJECT="${GOOGLE_CLOUD_PROJECT:-${GCP_PROJECT_ID:-${PROJECT_ID:-rails8-fl-20260907b-xm8ko4}}}"
    REGION="${GOOGLE_CLOUD_REGION:-${GCP_REGION:-${REGION:-europe-west1}}}"
    ACCOUNT="${GOOGLE_CLOUD_ACCOUNT:-${GCP_ACCOUNT:-${ACCOUNT:-student@example.com}}}"
    echo "⚙️ Configuring gcloud profile [${CONFIG_NAME}]..."
    gcloud config configurations create "${CONFIG_NAME}" 2>/dev/null || gcloud config configurations activate "${CONFIG_NAME}"
    echo "  👤 Account: ${ACCOUNT}"
    gcloud config set account "${ACCOUNT}"
    echo "  📦 Project: ${PROJECT}"
    gcloud config set project "${PROJECT}"
    echo "  🌍 Region: ${REGION}"
    gcloud config set compute/region "${REGION}"
    gcloud config set auth/impersonate_service_account ""
    echo "✅ gcloud profile [${CONFIG_NAME}] configured and active!"

# allow a Google account through IAP on the deployed Cloud Run service (Step 8 / Quest 1)
iap-allow account:
    #!/usr/bin/env bash
    set -euo pipefail
    ACCOUNT="{{ account }}"
    PROJECT="${GOOGLE_CLOUD_PROJECT:-$(gcloud config get-value project 2>/dev/null || true)}"
    REGION="${GOOGLE_CLOUD_REGION:-europe-west1}"
    SERVICE="${CLOUD_RUN_SERVICE:-blog}"
    case "${ACCOUNT}" in
        *@*) ;;
        *) echo "❌ Expected a Google account (name@domain), got '${ACCOUNT}'." >&2; exit 1 ;;
    esac
    if [ -z "${PROJECT}" ] || [ "${PROJECT}" = "(unset)" ]; then
        echo "❌ No project: set GOOGLE_CLOUD_PROJECT in .env or run 'just gcloud-config'." >&2
        exit 1
    fi
    echo "🛡️  Allowing ${ACCOUNT} through IAP on ${SERVICE} (${PROJECT}/${REGION})"
    # The role lives on the IAP resource: the Cloud Run IAM form fails with
    # "Role roles/iap.httpsResourceAccessor is not supported for this resource".
    gcloud iap web add-iam-policy-binding --project="${PROJECT}" \
        --resource-type=cloud-run --region="${REGION}" --service="${SERVICE}" \
        --member="user:${ACCOUNT}" --role="roles/iap.httpsResourceAccessor" >/dev/null
    # The service-level binding alone does not let the OAuth identity through.
    gcloud projects add-iam-policy-binding "${PROJECT}" \
        --member="user:${ACCOUNT}" --role="roles/iap.httpsResourceAccessor" \
        --condition=None --quiet >/dev/null
    echo "✅ Granted. IAM propagation takes a minute or two."
    echo "   Verify: curl -s -o /dev/null -w '%{http_code}\\n' https://<service-url>/   (302 = IAP in front)"
    echo "   Undo IAP: gcloud run services update ${SERVICE} --region=${REGION} --no-iap"

# check the status of conductor tracks
conductor-status:
	./conductor/bin/conductor-inspector --all --short

# create GCS bucket for Terraform remote state idempotently
create-tfstate-bucket:
	iac/bin/create-tfstate-bucket.sh

# initialize and apply terraform changes with remote state backend
terraform-apply:
	iac/bin/terraform-apply.sh

# compile workshop/SKELETON.md from workshop/skeleton.yaml
build-skeleton:
	ruby workshop/visualizer/build_skeleton.rb

# rewind configuration to workshop stage (1: stateless SQLite, 2: GCS private storage)
workshop-rewind stage="1":
	ruby bin/workshop_time_machine.rb rewind {{stage}}

# restore configuration to canonical gold standard (main)
workshop-restore-gold:
	ruby bin/workshop_time_machine.rb restore-gold

# run automated evaluations on workshop steps (default: step 0 or specify step)
workshop-eval step="all":
	ruby bin/workshop_eval.rb {{step}}

# run fast end-to-end UAT test for a workshop step in an isolated local git clone
workshop-uat step="1":
	ruby bin/workshop_uat.rb {{step}}

# Generate static HTML for GitHub pages from CODELAB.md and SKELETON.md (and sync DevSite index.lab.md if present)
build-ghpages:
	just build-skeleton
	@if [ -f private/sync_devsite_codelab.rb ]; then ruby private/sync_devsite_codelab.rb; fi
	ruby workshop/visualizer/build_ghpages.rb

# show registered users in a clean CLI table ordered by created_at DESC
show-users:
	cd blog && just show-users


# run local Workshop Hive leaderboard server (default port: 8090)
hive-dev port="8090":
	PORT={{port}} workshop/hive/bin/dev

# deploy Workshop Hive leaderboard to Cloud Run using workshop/hive/.env
hive-deploy:
	workshop/hive/bin/deploy

list:
    @just --list
    gh issue list

# 🧹 Clean Terraform downloaded provider binaries (.terraform/providers & modules, NEVER touching tfstate!), Rails tmp/log caches and node_modules (~1.5 GB)
clean:
    find . -maxdepth 6 \( -path '*/.terraform/providers' -o -path '*/.terraform/modules' -o -name 'node_modules' -o -name '.venv' -o -name 'venv' \) -type d -prune -exec rm -rf {} +
    rm -rf blog/tmp/cache/* blog/log/*.log slides/dist || true
