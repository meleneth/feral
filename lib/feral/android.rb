# frozen_string_literal: true

require_relative "dependency_versions"

module Feral
  # Android is a native Gradle/NDK project. Feral owns scaffolding and dispatch,
  # not the build. Existing projects can adopt the same script contract.
  module Android
    DRIVER = "android/build-in-docker.sh"
    REQUIRED = [DRIVER, "android/build-apk.sh", "android/Dockerfile",
                "android/settings.gradle", "android/build.gradle", "android/app/build.gradle",
                "android/app/src/main/AndroidManifest.xml"].freeze
    SDL = DependencyVersions.fetch("sdl3").tag
    NDK = "28.2.13676358"
    SDK = 35
    CMAKE = DependencyVersions::CMAKE_MINIMUM
    AGP = "8.7.3"

    def self.regular?(root, path)
      full = File.join(root, path)
      File.file?(full) && File.realpath(full) == full
    end

    def self.installed?(root)
      REQUIRED.all? { |path| regular?(root, path) }
    end

    def android
      edit("android", "Install Android build capability",
           "Build an Android debug APK using `feral build --configuration android` or `bash android/build-in-docker.sh`. Gradle, the SDK and NDK own the application build.") do |_document|
        root = @project.root
        directory = File.join(root, "android")
        if File.symlink?(directory) || (File.exist?(directory) && (!File.directory?(directory) || !Dir.empty?(directory)))
          raise Error, "existing Android project is incomplete; preserve it and provide the Android script contract" unless Android.installed?(root)
        else
          Android.files(@project.name).each { |path, source| scaffold(path, source) }
        end
        data = JSON.parse(File.binread(@project.path))
        unless data.fetch("configurations").include?("android")
          data.fetch("configurations") << "android"
          atomic_write(@project.path, JSON.pretty_generate(data) + "\n")
        end
      end
    end

    def self.files(name)
      # Java package segments cannot contain hyphens; prefix avoids keywords.
      package = "org.feral.app.p#{name.downcase.tr('-', '_')}"
      {
        DRIVER => docker_script,
        "android/build-apk.sh" => apk_script,
        "android/Dockerfile" => dockerfile,
        "android/.dockerignore" => "**\n!Dockerfile\n",
        "android/.gitignore" => "/vendor/\n/.gradle/\n/.build-home/\n/local.properties\n/app/build/\n/app/.cxx/\n/build/\n",
        "android/settings.gradle" => <<~GRADLE,
          pluginManagement {
              repositories { google(); mavenCentral(); gradlePluginPortal() }
          }
          dependencyResolutionManagement {
              repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
              repositories { google(); mavenCentral() }
          }
          rootProject.name = '#{name}'
          include ':app'
        GRADLE
        "android/build.gradle" => "plugins { id 'com.android.application' version '#{AGP}' apply false }\n",
        "android/app/build.gradle" => <<~GRADLE,
          plugins { id 'com.android.application' }
          def jobs = (System.getenv('CMAKE_BUILD_PARALLEL_LEVEL') ?: '#{DEFAULT_BUILD_JOBS}').toInteger()
          def abi = providers.environmentVariable('FERAL_ANDROID_ABI').getOrElse('arm64-v8a')
          if (!(abi in ['arm64-v8a', 'x86_64'])) {
              throw new GradleException("Unsupported Android ABI: " + abi)
          }
          android {
              namespace '#{package}'
              compileSdk #{SDK}
              buildToolsVersion '#{SDK}.0.0'
              ndkVersion '#{NDK}'
              defaultConfig {
                  applicationId '#{package}'
                  minSdk 26
                  targetSdk #{SDK}
                  versionCode 1
                  versionName '0.1.0'
                  ndk { abiFilters abi }
                  externalNativeBuild {
                      cmake {
                          arguments '-DANDROID_STL=c++_shared', "-DCMAKE_JOB_POOLS=feral_compile=$jobs", '-DCMAKE_JOB_POOL_COMPILE=feral_compile'
                          targets 'main'
                      }
                  }
              }
              externalNativeBuild {
                  cmake {
                      path '../native/CMakeLists.txt'
                      version '#{CMAKE}'
                  }
              }
              sourceSets {
                  main.java.srcDirs += rootProject.file('vendor/SDL/android-project/app/src/main/java')
              }
              packaging { jniLibs { useLegacyPackaging = true } }
          }
        GRADLE
        "android/app/src/main/AndroidManifest.xml" => <<~XML,
          <manifest xmlns:android="http://schemas.android.com/apk/res/android">
              <application android:label="#{name}" android:theme="@android:style/Theme.Material.NoActionBar.Fullscreen" android:allowBackup="false">
                  <activity android:name="org.libsdl.app.SDLActivity" android:exported="true"
                      android:configChanges="keyboard|keyboardHidden|orientation|screenSize|screenLayout|uiMode|density|navigation|smallestScreenSize|locale|layoutDirection|fontScale"
                      android:launchMode="singleTask">
                      <intent-filter>
                          <action android:name="android.intent.action.MAIN"/>
                          <category android:name="android.intent.category.LAUNCHER"/>
                      </intent-filter>
                  </activity>
              </application>
          </manifest>
        XML
        "android/native/CMakeLists.txt" => <<~CMAKE,
          cmake_minimum_required(VERSION #{CMAKE})
          project(android_app LANGUAGES C CXX)
          set(CMAKE_CXX_STANDARD 20)
          set(CMAKE_CXX_STANDARD_REQUIRED ON)
          set(CMAKE_CXX_EXTENSIONS OFF)
          set(SDL_SHARED ON CACHE BOOL "" FORCE)
          set(SDL_STATIC OFF CACHE BOOL "" FORCE)
          set(SDL_TEST_LIBRARY OFF CACHE BOOL "" FORCE)
          set(SDL_TESTS OFF CACHE BOOL "" FORCE)
          set(SDL_EXAMPLES OFF CACHE BOOL "" FORCE)
          add_subdirectory("../vendor/SDL" SDL EXCLUDE_FROM_ALL)
          # Link portable application libraries here as they are shared with desktop.
          add_library(main SHARED main.cpp)
          target_link_libraries(main PRIVATE SDL3::SDL3)
        CMAKE
        "android/native/main.cpp" => <<~'CPP',
          #include <SDL3/SDL.h>
          #include <SDL3/SDL_main.h>

          int main(int, char**) {
            if (!SDL_Init(SDL_INIT_VIDEO)) return 1;
            SDL_Window* window = SDL_CreateWindow("Android", 640, 480, SDL_WINDOW_FULLSCREEN);
            if (!window) { SDL_Quit(); return 1; }
            SDL_Renderer* renderer = SDL_CreateRenderer(window, nullptr);
            if (!renderer) { SDL_DestroyWindow(window); SDL_Quit(); return 1; }
            bool running = true;
            while (running) {
              SDL_Event event;
              while (SDL_PollEvent(&event)) {
                if (event.type == SDL_EVENT_QUIT) running = false;
              }
              SDL_SetRenderDrawColor(renderer, 24, 37, 56, 255);
              SDL_RenderClear(renderer);
              SDL_RenderPresent(renderer);
              SDL_Delay(16);
            }
            SDL_DestroyRenderer(renderer);
            SDL_DestroyWindow(window);
            SDL_Quit();
            return 0;
          }
        CPP
        "android/README.md" => <<~MD
          # Android
          This SDL3 starter has its own native entry point; it is not an automatic
          port of the desktop application. Link portable game libraries into
          android/native/CMakeLists.txt and replace the starter main.cpp.
          The SDK, NDK, CMake and Gradle plugin versions are declared in the
          checked-in files. Build with `bash android/build-in-docker.sh` from
          the checkout (Docker on Linux; downloading SDK packages accepts their
          licenses). No Feral, Cast or DAST installation is required.
          Set FERAL_ANDROID_ABI=x86_64 for an emulator; default is arm64-v8a.
          Install the debug APK with `adb install -r android/app/build/outputs/apk/debug/app-debug.apk`.
          Release signing, app store publication and gameplay porting are separate.
        MD
      }
    end

    def self.dockerfile
      packages = %w[openjdk-21-jdk-headless ca-certificates curl unzip git build-essential ninja-build cmake pkg-config glslang-tools llvm]
      DAST.build do
        from "ruby:4.0.10-trixie" do
          append_run "apt-get update && apt-get install -y --no-install-recommends #{packages.join(' ')} && rm -rf /var/lib/apt/lists/*"
          append_run 'mkdir -p /opt/android-sdk/cmdline-tools && curl -fsSL https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip -o /tmp/tools.zip && unzip -q /tmp/tools.zip -d /tmp/android-tools && mv /tmp/android-tools/cmdline-tools /opt/android-sdk/cmdline-tools/latest && rm -rf /tmp/tools.zip /tmp/android-tools'
          append_run "yes | /opt/android-sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=/opt/android-sdk --licenses >/dev/null && /opt/android-sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=/opt/android-sdk platform-tools 'platforms;android-#{SDK}' 'build-tools;#{SDK}.0.0' 'ndk;#{NDK}' 'cmake;#{CMAKE}'"
          workdir "/workspace"
        end
      end.to_source
    end

    def self.apk_script
      <<~'BASH'.gsub("@SDL_TAG@", SDL).sub("@JOBS@", BUILD_JOBS_SHELL)
        #!/usr/bin/env bash
        set -euo pipefail
        cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
        export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
        export ANDROID_SDK_ROOT="$ANDROID_HOME"
        export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}"
        export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
        mkdir -p vendor
        if [[ ! -e vendor/SDL ]]; then
          git clone --depth 1 --branch @SDL_TAG@ https://github.com/libsdl-org/SDL.git vendor/SDL
        fi
        [[ "$(git -C vendor/SDL describe --tags --exact-match HEAD)" == @SDL_TAG@ ]] || {
          echo "Unexpected SDL checkout; use the declared tag." >&2; exit 1;
        }
        bash vendor/SDL/android-project/gradlew -p "$PWD" --no-daemon --max-workers="@JOBS@" :app:assembleDebug
        printf 'APK: %s/app/build/outputs/apk/debug/app-debug.apk\n' "$PWD"
      BASH
    end

    def self.docker_script
      <<~'BASH'.sub("@JOBS@", BUILD_JOBS_SHELL)
        #!/usr/bin/env bash
        set -euo pipefail
        root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
        abi="${FERAL_ANDROID_ABI:-arm64-v8a}"
        [[ "$abi" == arm64-v8a || "$abi" == x86_64 ]] || { echo "Unsupported ABI: $abi" >&2; exit 2; }
        command -v docker >/dev/null || { echo "Docker is required." >&2; exit 1; }
        mkdir -p "$root/android/.build-home/gradle" "$root/android/.build-home/.android"
        scratch="$(mktemp -d)"
        trap 'rm -rf -- "$scratch"' EXIT
        docker build --platform linux/amd64 --iidfile "$scratch/image" "$root/android"
        docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" \
          -e HOME=/workspace/android/.build-home -e JAVA_TOOL_OPTIONS=-Duser.home=/workspace/android/.build-home \
          -e CMAKE_BUILD_PARALLEL_LEVEL="@JOBS@" \
          -e GRADLE_USER_HOME=/workspace/android/.build-home/gradle \
          -e ANDROID_USER_HOME=/workspace/android/.build-home/.android \
          -e ANDROID_HOME=/opt/android-sdk -e FERAL_ANDROID_ABI="$abi" \
          -v "$root:/workspace" "$(cat "$scratch/image")" bash android/build-apk.sh
      BASH
    end
  end
end
