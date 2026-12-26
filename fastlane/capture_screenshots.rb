#
# This source file is part of the My Heart Counts iOS open-source project
#
# SPDX-FileCopyrightText: 2026 Stanford University
#
# SPDX-License-Identifier: MIT
#

# Captures the App Store and README screenshots; see SCREENSHOTS.md.
# Usage: ruby capture_screenshots.rb <derived data path> [all | pro_max,duo,readme_dark] [all | es-ES,stats,en-US/home]

require "fileutils"
require "json"
require "open3"
require "socket"

ROOT = File.expand_path("..", __dir__)
STORE = File.join(ROOT, "fastlane/screenshots")
README_IMAGES = File.join(ROOT, "assets/screenshots")
TEST_PLAN = "MyHeartCounts Screenshots"
DEVICE_FRAME = File.join(ROOT, "assets/device-frame.png")

# With more of them at the same time, new simulators can become too slow for the test.
MAX_SIMULATORS = 2

# The order in which the App Store shows the scenes. The names are the ones `MHCScreenshotting` uses.
SCENES = %w[home dashboard stats survey sleep nudge article].freeze
LOCALES = %w[en-US es-ES en-GB].freeze
# The README's images, by the scene they show. The light ones are captured together with the App Store's.
README_MODEL = "iPhone 18 Pro Max"
README_SCENES = {
  "en-US/home" => "nudge",
  "en-US/dashboard" => "dashboard",
  "en-US/stats" => "stats",
  "es-ES/home" => "home_es"
}.freeze

# One pass through the app, on a simulator of its own.
Run = Struct.new(:name, :model, :size, :screenshots, :file_prefix, :appearance, :display, keyword_init: true)

def store_screenshots(scenes)
  LOCALES.product(scenes).map { |locale, scene| "#{locale}/#{scene}" }
end

RUNS = {
  "pro_max" => [
    Run.new(name: "Pro Max", model: README_MODEL, size: [1320, 2868],
            screenshots: store_screenshots(SCENES), file_prefix: "APP_IPHONE_67")
  ],
  "duo" => [
    Run.new(name: "Duo Outer", model: "iPhone Duo", size: [1398, 2034], display: "outer",
            screenshots: store_screenshots(%w[home survey sleep]), file_prefix: "APP_IPHONE_DUO_OUTER"),
    Run.new(name: "Duo Inner", model: "iPhone Duo", size: [2853, 2007], display: "inner",
            screenshots: store_screenshots(%w[dashboard stats]), file_prefix: "APP_IPHONE_DUO_INNER")
  ],
  "readme_dark" => [
    Run.new(name: "README Dark", model: README_MODEL, size: [1320, 2868], appearance: "dark", screenshots: README_SCENES.keys)
  ]
}.freeze

def output(*command)
  stdout, stderr, status = Open3.capture3(*command)
  raise "#{command.first(3).join(' ')} failed: #{stderr.strip}" unless status.success?
  stdout.strip
end

def store_path(run, screenshot)
  locale, scene = screenshot.split("/")
  index = SCENES.index(scene)
  File.join(STORE, locale, "#{index}_#{run.file_prefix}_#{index}.png")
end

def with_simulator(run, runtimes, sdk)
  runtime = runtimes.find do |entry|
    entry["isAvailable"] && entry["version"] == sdk && entry.fetch("supportedDeviceTypes", []).any? { |type| type["name"] == run.model }
  end
  raise "Install the iOS #{sdk} simulator runtime for the #{run.model}." unless runtime
  device = output("xcrun", "simctl", "create", "MHC Screenshots (#{run.name})", run.model, runtime.fetch("identifier"))
  begin
    output("xcrun", "simctl", "bootstatus", device, "-b")
    output("xcrun", "simctl", "ui", device, "appearance", run.appearance || "light")
    output("xcrun", "simctl", "status_bar", device, "override", "--time", "09:41", "--dataNetwork", "wifi", "--wifiMode", "active",
           "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--operatorName", "",
           "--batteryState", "discharging", "--batteryLevel", "100")
    yield device
  ensure
    system("xcrun", "simctl", "shutdown", device, err: File::NULL)
    system("xcrun", "simctl", "delete", device)
  end
end

# The test brings one scene after the other on screen, and creates a `.ready` file once there is something to capture.
# It continues when the `.png` file next to it exists.
def capture_and_save(run, device, directory, test_run)
  log = File.join(directory, "test.log")
  environment = {
    "TEST_RUNNER_MHC_SCREENSHOT_DIRECTORY" => directory,
    "TEST_RUNNER_MHC_SCREENSHOTS" => run.screenshots.join(",")
  }
  environment["TEST_RUNNER_MHC_SCREENSHOT_DISPLAY"] = run.display if run.display
  display = { "outer" => ["--display", "primary"], "inner" => ["--display", "primary-1"] }.fetch(run.display, [])
  pid = Process.spawn(environment, "xcrun", "xcodebuild", "test-without-building", "-xctestrun", test_run,
                      "-destination", "platform=iOS Simulator,id=#{device}", "-resultBundlePath", File.join(directory, "test.xcresult"),
                      "-parallel-testing-enabled", "NO", "-default-test-execution-time-allowance", "3600", %i[out err] => log)
  task = Process.detach(pid)
  capture_error = nil
  begin
    while task.alive?
      Dir.glob(File.join(directory, "*/*.ready")).each do |marker|
        image = marker.delete_suffix(".ready")
        output("xcrun", "simctl", "io", device, "screenshot", *display, "--type=png", "--mask=ignored", "#{image}.partial")
        File.delete(marker)
        # renamed only once it is complete, so that the test doesn't continue too early
        File.rename("#{image}.partial", "#{image}.png")
        puts "#{run.name}: captured #{image.delete_prefix("#{directory}/")}"
      end
      sleep 0.1
    end
  rescue StandardError => e
    capture_error = e.message
    Process.kill("TERM", pid) if task.alive?
    task.join
  end
  # Also saves what was captured before a failure, so that only the rest needs another run.
  images = run.screenshots.to_h { |screenshot| [screenshot, File.join(directory, "#{screenshot}.png")] }
  images.select! { |_, image| File.file?(image) }
  images.each do |screenshot, image|
    size = File.binread(image, 8, 16).unpack("NN")
    raise "#{screenshot} is #{size.join('×')}, expected #{run.size.join('×')}." unless size == run.size
  end
  save(run, images)
  missing = run.screenshots - images.keys
  return if task.value.success? && missing.empty?
  raise [capture_error || "The test failed", ("missing: #{missing.join(',')}" unless missing.empty?), "see #{log}"].compact.join("; ")
ensure
  if task&.alive?
    Process.kill("TERM", pid)
    task.join
  end
end

def process(screenshot, destination, *device_frame)
  output("xcrun", "swift", File.join(ROOT, "fastlane/process_screenshot.swift"), screenshot, destination, *device_frame)
end

def save(run, images)
  images.each do |screenshot, image|
    process(image, store_path(run, screenshot)) if run.file_prefix
    readme_image = README_SCENES[screenshot]
    next unless readme_image && run.model == README_MODEL
    suffix = run.appearance ? "~#{run.appearance}" : ""
    process(image, File.join(README_IMAGES, "#{readme_image}#{suffix}.png"), DEVICE_FRAME)
  end
end

derived_data = File.expand_path(ARGV.fetch(0))
keys = ARGV.fetch(1, "all") == "all" ? RUNS.keys : ARGV[1].split(",").uniq
abort("Choose from #{RUNS.keys.join(', ')}.") unless !keys.empty? && (keys - RUNS.keys).empty?
runs = keys.flat_map { |key| RUNS.fetch(key) }
unless ARGV.fetch(2, "all") == "all"
  filter = ARGV[2].split(",").map(&:strip)
  abort("Pass at least one language, scene or screenshot.") if filter.empty?
  names = ->(screenshot) { [screenshot, *screenshot.split("/")] }
  unknown = filter - runs.flat_map(&:screenshots).flat_map(&names)
  abort("No screenshot matches #{unknown.join(', ')}.") unless unknown.empty?
  runs = runs.map(&:dup).each { |run| run.screenshots = run.screenshots.select { |screenshot| names.(screenshot).intersect?(filter) } }
  runs = runs.reject { |run| run.screenshots.empty? }
end
# The auth and Firestore emulators; see SCREENSHOTS.md.
[9099, 8080].each do |port|
  TCPSocket.new("localhost", port).close
rescue SystemCallError
  abort("Start the Firebase emulators first: nothing is listening on port #{port}.")
end

sdk = output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
runtimes = JSON.parse(output("xcrun", "simctl", "list", "runtimes", "--json")).fetch("runtimes")
system("xcrun", "xcodebuild", "build-for-testing", "-project", File.join(ROOT, "MyHeartCounts.xcodeproj"), "-scheme", "MyHeartCounts",
       "-testPlan", TEST_PLAN, "-configuration", "Debug", "-destination", "generic/platform=iOS Simulator",
       "-derivedDataPath", derived_data, "-skipPackagePluginValidation", "-skipMacroValidation", "ARCHS=arm64", "-quiet", exception: true)
test_run = Dir.glob(File.join(derived_data, "Build/Products/MyHeartCounts_#{TEST_PLAN}_iphonesimulator#{sdk}-*.xctestrun")).first
abort("The build didn't produce a test run for iOS #{sdk}.") unless test_run

queue = Queue.new(runs).close
workers = Array.new(MAX_SIMULATORS) do
  Thread.new do
    failures = []
    while (run = queue.pop)
      begin
        # Also holds the test's log and results, in case something goes wrong.
        directory = File.join(derived_data, "Screenshots", run.name)
        FileUtils.rm_rf(directory)
        FileUtils.mkdir_p(directory)
        with_simulator(run, runtimes, sdk) { |device| capture_and_save(run, device, directory, test_run) }
      rescue StandardError => e
        failures << "#{run.name}: #{e.message}"
      end
    end
    failures
  end
end
failures = workers.flat_map(&:value)
abort(failures.join("\n")) unless failures.empty?
