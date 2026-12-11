# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/altool_output"

# Stands in for Fastlane's UI so the filter can be exercised without Fastlane.
module FastlaneCore
  module UI
    def self.important(message)
      (@messages ||= []) << message
    end
  end
end

class AltoolOutputTest < Minitest::Test
  # The line as Fastlane's ERROR regex captures it from altool (Xcode 27.2).
  NOISE = "[ContentDelivery.Uploader.7993801580] Failed to create URL for " \
          "'CDUploaderStateInfoResumeFilePath'. The file doesn’t exist. (4) The file doesn’t exist."
  SUCCEEDED = "UPLOAD SUCCEEDED with no errors\n"
  NON_ZERO_EXIT = "The call to the altool completed with a non-zero exit status: 1. This indicates a failure."

  def noise?(errors, lines)
    AltoolOutput.only_resume_file_noise?(errors: errors, lines: lines)
  end

  def test_the_resume_file_line_after_a_successful_upload_is_noise
    assert noise?([NOISE], ["Uploading…\n", "ERROR: #{NOISE}\n", SUCCEEDED])
  end

  def test_altools_raw_bytes_are_read_as_utf8
    assert noise?([NOISE.b], ["ERROR: #{NOISE}\n".b, SUCCEEDED.b])
  end

  # As captured when build 2026121201 was uploaded: altool ends the coloured
  # line with a reset code, before the terminal's carriage return.
  def test_altools_colour_codes_are_ignored
    captured = "#{NOISE}\e[0m\r"
    assert noise?([captured], ["2026-12-12 03:43:41.596 \e[1m\e[31mERROR: #{captured}\n", "UPLOAD SUCCEEDED with no errors\r\n"])
    refute noise?(["The bundle version must be higher.\e[0m\r"], [SUCCEEDED])
  end

  def test_the_resume_file_line_without_upload_succeeded_is_a_failure
    refute noise?([NOISE], ["ERROR: #{NOISE}\n"])
    refute noise?([NOISE], [])
  end

  def test_any_other_error_is_a_failure
    refute noise?([NOISE, NON_ZERO_EXIT], [SUCCEEDED])
    refute noise?([NOISE, "The bundle version must be higher."], [SUCCEEDED])
    refute noise?(["The bundle version must be higher."], [SUCCEEDED])
  end

  def test_only_the_exact_line_counts
    refute noise?(["#{NOISE} Upload aborted."], [SUCCEEDED])
    refute noise?(["Upload aborted: #{NOISE}"], [SUCCEEDED])
    refute noise?(["Failed to create URL for 'CDUploaderStateInfoSomethingElse'. The file doesn’t exist. (4)"],
                  [SUCCEEDED])
  end

  def test_no_errors_is_not_noise
    refute noise?([], [SUCCEEDED])
    refute noise?(nil, nil)
  end

  # Mimics FastlaneCore::AltoolTransporterExecutor: execute returns whether
  # @errors is empty and leaves altool's output in @all_lines.
  class FakeExecutor
    attr_reader :errors

    def initialize(errors, lines)
      @scripted_errors = errors
      @scripted_lines = lines
    end

    def execute(_command, _hide_output)
      @errors = @scripted_errors.dup
      @all_lines = @scripted_lines.dup
      @errors.empty?
    end
  end

  def filtered_executor(errors, lines)
    executor_class = Class.new(FakeExecutor)
    AltoolOutput.ignore_resume_file_noise!(executor_class)
    AltoolOutput.ignore_resume_file_noise!(executor_class)
    executor_class.new(errors, lines)
  end

  def test_the_filter_passes_a_successful_upload_with_only_the_noise
    executor = filtered_executor([NOISE], ["ERROR: #{NOISE}\n", SUCCEEDED])
    assert_equal true, executor.execute("xcrun altool", true)
    assert_empty executor.errors
  end

  def test_the_filter_keeps_every_other_failure
    executor = filtered_executor([NOISE, NON_ZERO_EXIT], ["ERROR: #{NOISE}\n", SUCCEEDED])
    assert_equal false, executor.execute("xcrun altool", true)
    assert_equal [NOISE, NON_ZERO_EXIT], executor.errors

    executor = filtered_executor([NOISE], ["ERROR: #{NOISE}\n"])
    assert_equal false, executor.execute("xcrun altool", true)
  end

  def test_the_filter_leaves_a_clean_upload_alone
    executor = filtered_executor([], [SUCCEEDED])
    assert_equal true, executor.execute("xcrun altool", true)
  end

  def test_the_filter_is_prepended_once
    executor_class = Class.new(FakeExecutor)
    AltoolOutput.ignore_resume_file_noise!(executor_class)
    AltoolOutput.ignore_resume_file_noise!(executor_class)
    assert_equal 1, executor_class.ancestors.count(AltoolOutput::ResumeFileNoiseFilter)
  end
end
