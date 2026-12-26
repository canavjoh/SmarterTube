#!/usr/bin/env ruby
# Removes every Firebase reference from the Xcode project, using the xcodeproj library rather
# than editing project.pbxproj by hand (see AGENTS.md). Safe to run repeatedly.
require "xcodeproj"

path = File.expand_path("../SmartTubeApp/SmartTubeApp.xcodeproj", __dir__)
project = Xcodeproj::Project.open(path)
removed = []

project.targets.each do |target|
  next unless target.respond_to?(:shell_script_build_phases)
  target.shell_script_build_phases.select { |p| p.shell_script.to_s =~ /firebase|crashlytics/i }.each do |phase|
    removed << "#{target.name}: script phase #{phase.display_name}"
    phase.remove_from_project
  end
end

project.files.select { |f| f.path.to_s.end_with?("GoogleService-Info.plist") }.each do |file|
  removed << "file #{file.path}"
  file.build_files.each(&:remove_from_project)
  file.remove_from_project
end

if removed.empty?
  puts "Nothing to remove."
else
  project.save
  puts removed
end
