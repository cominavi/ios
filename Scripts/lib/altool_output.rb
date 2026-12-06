# frozen_string_literal: true

# Reads the errors that Fastlane collects from `xcrun altool`.
module AltoolOutput
  # Xcode 27.2's altool logs this line as `ERROR:` after every upload,
  # including ones that end with "UPLOAD SUCCEEDED with no errors": it
  # cannot remove a resume file that it never wrote. Fastlane counts any
  # `ERROR:` line as a failed upload.
  RESUME_FILE_NOISE = "Failed to create URL for 'CDUploaderStateInfoResumeFilePath'"
  OUTPUT_MARKER = "[Application Loader Error Output]:"

  # True when Fastlane's upload error holds altool's resume-file line and
  # nothing else, so the IPA was uploaded. Any other error, or a non-zero
  # exit status (which Fastlane adds as its own line), is a real failure.
  def self.only_resume_file_noise?(message)
    output = message.to_s.split(OUTPUT_MARKER, 2)[1]
    return false if output.nil?

    lines = output.lines.map(&:strip).reject(&:empty?)
    !lines.empty? && lines.all? { |line| line.include?(RESUME_FILE_NOISE) }
  end
end
