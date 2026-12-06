# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/altool_output"

class AltoolOutputTest < Minitest::Test
  NOISE = "[ContentDelivery.Uploader.7993801580] Failed to create URL for " \
          "'CDUploaderStateInfoResumeFilePath'. The file doesn’t exist. (4) The file doesn’t exist."

  def test_the_resume_file_line_alone_is_noise
    message = "Error uploading ipa file: \n [Application Loader Error Output]: #{NOISE}"
    assert AltoolOutput.only_resume_file_noise?(message)
  end

  def test_another_error_beside_it_is_a_failure
    message = "Error uploading ipa file: \n [Application Loader Error Output]: #{NOISE}\n" \
              "The call to the altool completed with a non-zero exit status: 1. This indicates a failure."
    refute AltoolOutput.only_resume_file_noise?(message)
  end

  def test_other_errors_are_failures
    refute AltoolOutput.only_resume_file_noise?(
      "Error uploading ipa file: \n [Application Loader Error Output]: The bundle version must be higher."
    )
    refute AltoolOutput.only_resume_file_noise?("Error uploading ipa file: \n [Application Loader Error Output]: ")
    refute AltoolOutput.only_resume_file_noise?("Could not find app")
  end
end
