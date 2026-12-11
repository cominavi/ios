# frozen_string_literal: true

# Decides whether an `xcrun altool` upload that Fastlane reports as failed
# actually succeeded.
module AltoolOutput
  # Xcode 27.2's altool logs this line as `ERROR:` after every upload,
  # including ones that end with "UPLOAD SUCCEEDED with no errors": it
  # cannot remove a resume file that it never wrote. Fastlane 2.232.2 (the
  # Gemfile's version) counts any `ERROR:` line as a failed upload, so the
  # lane stops before it sets What to Test. Fastlane 2.240.1 ignores errors
  # once altool reports success, so there this filter never runs.
  RESUME_FILE_NOISE = /
    \A
    (?:\[ContentDelivery\.Uploader\.\h+\]\s+)?
    Failed\ to\ create\ URL\ for\ 'CDUploaderStateInfoResumeFilePath'\.
    \ The\ file\ doesn['’]t\ exist\.\ \(4\)
    (?:\ The\ file\ doesn['’]t\ exist\.)?
    \z
  /x
  UPLOAD_SUCCEEDED = "UPLOAD SUCCEEDED with no errors"

  # True only when altool printed "UPLOAD SUCCEEDED with no errors" and every
  # error Fastlane collected is the resume-file line. Any other error,
  # including the line Fastlane adds for a non-zero exit status, keeps the
  # upload a failure.
  def self.only_resume_file_noise?(errors:, lines:)
    errors = Array(errors).map { |error| text(error).strip }
    return false if errors.empty?
    return false unless Array(lines).any? { |line| text(line).include?(UPLOAD_SUCCEEDED) }

    errors.all? { |error| error.match?(RESUME_FILE_NOISE) }
  end

  # altool's output reaches Fastlane as raw bytes; read it as UTF-8 so the
  # curly apostrophe in the resume-file line can match. Fastlane runs altool
  # in a pseudo-terminal, so altool colours its errors: drop the colour codes.
  def self.text(value)
    value.to_s.dup.force_encoding(Encoding::UTF_8).scrub.gsub(/\e\[[0-9;]*m/, "")
  end
  private_class_method :text

  # Prepended to FastlaneCore::AltoolTransporterExecutor, the only place that
  # sees both altool's full output and the errors Fastlane drew from it. When
  # the resume-file line is the only error of a successful upload, the upload
  # counts as succeeded and Fastlane carries on, setting What to Test itself.
  module ResumeFileNoiseFilter
    def execute(*args, &block)
      succeeded = super
      return succeeded if succeeded
      return succeeded unless AltoolOutput.only_resume_file_noise?(errors: @errors, lines: @all_lines)

      FastlaneCore::UI.important("altool uploaded the IPA and logged only its resume-file error; continuing.")
      @errors.clear
      true
    end
  end

  def self.ignore_resume_file_noise!(executor = FastlaneCore::AltoolTransporterExecutor)
    executor.prepend(ResumeFileNoiseFilter) unless executor <= ResumeFileNoiseFilter
  end
end
