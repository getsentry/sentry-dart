require 'minitest/autorun'
require 'open3'
require_relative 'ci-plan'

class CIPlanTest < Minitest::Test
  BASELINE = %w[changes validation analyze].freeze
  ALL_PLATFORMS = %w[shared android cocoa desktop web].to_h { |key| [key, true] }.freeze

  def plan(files, affected: [], ignored: [], platforms: ALL_PLATFORMS, **options)
    build_plan(files, ignored, affected, platforms, **options)
  end

  def workflow(name)
    YAML.safe_load_file(".github/workflows/#{name}.yml", aliases: true)
  end

  def test_package_documentation_runs_only_its_pana_job
    file = 'packages/dio/README.md'
    result = plan([file], ignored: [file], affected: %w[sentry_dio sentry_flutter_example])
    assert_equal BASELINE, result.fetch('blocking')
    assert_equal ['packages/dio'], result.fetch('pana').map { |entry| entry.fetch('package') }
    refute result.fetch('integration')
    refute result.fetch('dart_e2e')
  end

  def test_root_readme
    result = plan(['README.md'], ignored: ['README.md'])
    assert_equal BASELINE, result.fetch('blocking')
    assert_empty result.fetch('pana')
  end

  def test_root_apps_work_without_a_melos_package
    assert_equal BASELINE + ['minimum'], plan(['min_version_test/pubspec.yaml']).fetch('blocking')
    result = plan(['e2e_test/bin/main.dart'])
    assert result.fetch('dart_e2e')
    assert_equal BASELINE, result.fetch('blocking')
  end

  def test_dio_selects_flutter_example_and_direct_minimum_version_dependency
    result = plan(['packages/dio/lib/src/client.dart'], affected: %w[sentry_dio sentry_flutter_example])
    assert_equal (BASELINE + %w[dio flutter minimum]).sort, result.fetch('blocking').sort
    assert result.fetch('integration')
    refute result.fetch('dart_e2e')
  end

  def test_android_edit_mixed_with_docs
    platforms = ALL_PLATFORMS.transform_values { false }.merge('android' => true)
    result = plan(['packages/flutter/android/build.gradle', 'README.md'], ignored: ['README.md'],
                  affected: %w[sentry_flutter sentry_flutter_example sentry_webview_flutter],
                  platforms: platforms)
    assert_equal (BASELINE + %w[flutter webview minimum kotlin]).sort, result.fetch('blocking').sort
    assert result.fetch('integration')
    assert_empty result.fetch('pana')
  end

  def test_webview_runs_example_but_does_not_select_minimum_version_app
    result = plan(['packages/sentry_webview_flutter/lib/plugin.dart'],
                  affected: %w[sentry_webview_flutter sentry_flutter_example])
    assert_equal (BASELINE + %w[webview flutter]).sort, result.fetch('blocking').sort
    assert result.fetch('integration')
  end

  def test_fallbacks_match_full_push_coverage
    full = plan([], push: true)
    assert_equal full, plan(['new-config'])
    assert_equal full, plan(['packages/dart/lib/sentry.dart'], affected: ['sentry'])
    assert_equal full, plan(['packages/dio/lib/moved.dart'])
    assert_equal full, plan(['packages/previous/pubspec.yaml'], removed_manifest: true)
    assert full.fetch('dart_e2e')
  end

  def test_workflow_inventory
    jobs = workflow('ci').fetch('jobs')
    blocking = plan([], push: true).fetch('blocking')
    assert_equal blocking.sort, jobs.fetch('preview').fetch('needs').sort
    packages = Dir['packages/*/pubspec.yaml'].filter_map do |path|
      package_job(File.basename(File.dirname(path))) unless YAML.safe_load_file(path)['publish_to'] == 'none'
    end
    advisory = %w[integration dart_e2e pana] + (packages - ['webview']).map { |id| "#{id}_beta" }
    assert_equal (blocking + advisory + ['preview']).sort, jobs.keys.sort
    packages.each do |id|
      assert_includes jobs.fetch(id).fetch('if'), "'#{id}'"
      next if id == 'webview'
      assert_equal jobs.fetch(id).fetch('uses'), jobs.fetch("#{id}_beta").fetch('uses')
      assert_equal 'beta', jobs.fetch("#{id}_beta").fetch('with').fetch('channel')
    end

    # Psych parses the unquoted YAML key "on" as true.
    standalone = Dir['.github/workflows/*.yml'].filter_map do |path|
      events = YAML.safe_load_file(path, aliases: true).fetch(true)
      File.basename(path, '.yml') if (events.keys & %w[pull_request pull_request_target]).any?
    end
    assert_equal %w[changelog-preview changes-in-high-risk-code ci native-bump-recheck pr-classifiers pr-title size-analysis testflight], standalone.sort
  end

  def test_gate_requires_selected_success_and_accepts_intentional_skips
    gate = workflow('ci').fetch('jobs').fetch('preview')
    script = gate.fetch('steps').last.fetch('run')
    jobs = BASELINE.to_h { |id| [id, {result: 'success'}] }
    jobs['changes'][:outputs] = {plan: JSON.generate(blocking: BASELINE + ['dart'])}
    jobs['dart'] = {result: 'success'}
    jobs['flutter'] = {result: 'skipped'}
    passes = -> { Open3.capture3({'JOBS' => JSON.generate(jobs)}, 'bash', '-ec', script).last.success? }
    assert passes.call
    %w[skipped cancelled failure].each do |result|
      jobs['dart'][:result] = result
      refute passes.call, result
    end
    jobs['dart'][:result] = 'success'
    jobs['changes'][:outputs] = {}
    refute passes.call
  end
end
