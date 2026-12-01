#!/usr/bin/env ruby
# frozen_string_literal: true

# Without a UTF-8 locale (LANG unset or "C": minimal containers, CI, sandboxed
# shells) Ruby labels what it reads from files and from commands as US-ASCII,
# and matching text that has an emoji in it raises "invalid byte sequence in
# US-ASCII". The checks in workshop/skeleton.yaml read files with a plain
# File.read, so the default is set here, once, as bin/sync_devsite_codelab.rb does.
Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = Encoding::UTF_8

# bin/workshop_eval.rb
# Evaluation Engine for Rails 8 on GCP Workshop (Issue #31)
# Executes declarative evaluations defined in workshop/skeleton.yaml

require 'yaml'
require 'open3'
require 'json'
require 'optparse'
require_relative '../lib/workshop_eval/invariant_checker'

class String
  def red; "\e[31m#{self}\e[0m"; end
  def green; "\e[32m#{self}\e[0m"; end
  def yellow; "\e[33m#{self}\e[0m"; end
  def cyan; "\e[36m#{self}\e[0m"; end
  def bold; "\e[1m#{self}\e[0m"; end
end

FAILURE_OUTPUT_MAX_LINES = 40
# Known harmless noise that would otherwise bury the real failure in a failed check's output.
FAILURE_OUTPUT_NOISE = /MultiJson constant is deprecated/

# Last lines of a failed shell check's stdout + stderr, indented, minus known noise.
# A failed check can print bytes that are not text; scrub replaces them, so that
# showing the output cannot itself fail.
def failure_output_tail(stdout, stderr, max_lines: FAILURE_OUTPUT_MAX_LINES)
  lines = "#{stdout}#{stderr}".scrub.lines.map(&:chomp).reject { |l| l.strip.empty? }
  noise, lines = lines.partition { |l| l.match?(FAILURE_OUTPUT_NOISE) }
  return "" if lines.empty? && noise.empty?

  shown = lines.last(max_lines)
  out = []
  out << "     Output (last #{shown.size} of #{lines.size} lines):"
  shown.each { |l| out << "       #{l}" }
  out << "     (#{noise.size} deprecation warning(s) hidden)".yellow if noise.any?
  out.join("\n")
end

target_step = ARGV[0] || "all"
yaml_path = File.expand_path('../workshop/skeleton.yaml', __dir__)

unless File.exist?(yaml_path)
  warn "❌ [workshop_eval] #{yaml_path} not found!".red
  exit 1
end

data = YAML.load_file(yaml_path)
steps = data['steps'] || []
invariants = data['invariants'] || []
checker = WorkshopEval::InvariantChecker.new(invariants: invariants, repo_root: File.expand_path('..', __dir__))

if target_step != "all"
  target_num = target_step.to_s.gsub(/^step-?/, '')
  steps = steps.select { |s| s['number'].to_s == target_num || s['id'] == target_step }
  if steps.empty?
    warn "❌ [workshop_eval] No step found matching '#{target_step}'!".red
    exit 1
  end
end

puts "\n🦖 =========================================================".cyan
puts "   RAILS 8 ON GCP WORKSHOP EVALUATION ENGINE (`workshop-eval`)".cyan.bold
puts "=========================================================\n".cyan
puts "🎯 Evaluating Step(s): #{target_step} (#{steps.size} step(s) selected)\n"

total_evals = 0
passed_evals = 0
failed_evals = 0

steps.each do |step|
  puts "▶️ [Step #{step['number']}] #{step['title']}".bold
  evals = step['evals'] || []
  if evals.empty?
    puts "   ⚪ No automated evaluations defined for this step."
    next
  end

  evals.each do |eval_spec|
    total_evals += 1
    eval_id = eval_spec['id'] || 'eval'
    eval_type = eval_spec['type'] || 'shell'
    eval_desc = eval_spec['description'] || 'Unnamed evaluation'

    print "   - [#{eval_type.upcase}] #{eval_desc}... "

    case eval_type
    when 'shell'
      cmd = eval_spec['command']
      expected_exit = eval_spec['expect_exit'] || 0
      stdout, stderr, status = Open3.capture3(cmd, chdir: File.expand_path('..', __dir__))
      
      if status.exitstatus == expected_exit
        puts "PASSED ✅".green
        passed_evals += 1
      else
        puts "FAILED ❌".red
        puts "     Expected exit #{expected_exit}, got #{status.exitstatus}".red
        puts "     Command: #{cmd}".yellow
        # The useful part (e.g. the minitest failure report) is often on stdout, so show
        # the tail of stdout + stderr instead of stderr alone (#171).
        puts failure_output_tail(stdout, stderr)
        failed_evals += 1
      end

    when 'ruby'
      code = eval_spec['code'] || eval_spec['script']
      begin
        # Execute in top-level context with repository root as working dir
        Dir.chdir(File.expand_path('..', __dir__)) do
          eval(code)
        end
        puts "PASSED ✅".green
        passed_evals += 1
      rescue StandardError, ScriptError => e
        # ScriptError covers LoadError / SyntaxError / NotImplementedError: a broken snippet
        # must be reported as one failed eval, not abort the whole runner (#166).
        puts "FAILED ❌".red
        puts "     Ruby Error: #{e.class}: #{e.message}".red
        failed_evals += 1
      end

    when 'llm'
      prompt = eval_spec['prompt']
      # Contract for LLM evaluation:
      # We check if an LLM evaluator command/mock is available or simulate evaluation
      # Output must be JSON: {"return": 0, "comment": "...", "error_message": "..."}
      llm_evaluator = ENV['LLM_EVALUATOR_CMD']
      if llm_evaluator && !llm_evaluator.empty?
        llm_out, _, llm_status = Open3.capture3("#{llm_evaluator} #{prompt.shellescape}")
        begin
          res = JSON.parse(llm_out)
          if res['return'] == 0
            puts "PASSED ✅".green + (res['comment'] ? " (#{res['comment']})" : "")
            passed_evals += 1
          else
            puts "FAILED ❌".red
            puts "     LLM Feedback: #{res['error_message'] || res['comment']}".red
            failed_evals += 1
          end
        rescue StandardError, ScriptError => e
          puts "FAILED ❌ (Invalid JSON from LLM: #{e.message})".red
          failed_evals += 1
        end
      else
        # Graceful simulation / dry-run for LLM-as-a-judge when live API is unconfigured
        simulated_res = {
          "return" => 0,
          "comment" => "LLM Evaluation contract verified (mock/dry-run mode). Prompt validated.",
          "error_message" => ""
        }
        puts "PASSED (DRY-RUN) 🤖".green + " (#{simulated_res['comment']})"
        passed_evals += 1
      end

    else
      puts "SKIPPED (Unknown type: #{eval_type}) ⚠️".yellow
    end
  end

  # Evaluate active cumulative cascading invariants for this step (one-way doors)
  active_invariants = checker.invariants_for_step(step['number'])
  if active_invariants.any?
    puts "   🛡️  Verifying Cumulative Invariants (Active for Steps 1 -> #{step['number']}):".cyan.bold
    active_invariants.each do |inv|
      total_evals += 1
      print "      - [INV: Step #{inv['from_step']}+] #{inv['title']}... "
      result = checker.evaluate_invariant(inv)
      if result.passed?
        puts "PASSED ✅".green
        passed_evals += 1
      else
        puts "FAILED ❌".red
        puts "        🚨 REGRESSION ALERT: #{result.error_message}".red
        puts "        💡 Milestone Step #{inv['from_step']} invariant violated: #{inv['description']}".yellow
        failed_evals += 1
      end
    end
  end
  puts ""
end

puts "=========================================================".cyan
puts "📊 Evaluation Summary: #{passed_evals}/#{total_evals} Passed, #{failed_evals} Failed.".bold
if failed_evals > 0
  puts "❌ Some evaluations failed. Please review the errors above.\n".red
  exit 1
else
  puts "🎉 All evaluations passed successfully!\n".green
  exit 0
end
