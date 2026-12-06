module Feral
  module DebianPackaging
    def deb
      package = @project.name.downcase.tr("_", "-")
      raise Error, "invalid Debian package name" unless /\A[a-z0-9][a-z0-9+.-]+\z/.match?(package)
      edit("deb", "Add Debian binary packaging", "Edit and commit `packaging/debian/metadata.cmake`, then run `feral package` (native Release). Packages appear in `build/desktop/release/packages/`. Requires CPack, dpkg and dpkg-dev.") do |document|
        declaration = document.target(@project.name).declaration
        raise Error, "Debian packaging requires an executable" unless declaration.name.casecmp?("add_executable")
        raise Error, "existing CPack configuration requires manual integration" if document.commands(:include).any? { |c| c.arguments.first&.raw&.casecmp?("CPack") }
        scaffold("packaging/debian/metadata.cmake", deb_metadata(package))
        scaffold("packaging/debian/README.md", deb_instructions)
        scaffold("cmake/FeralDeb.cmake", deb_module)
        scaffold("packaging/debian/validate.cmake", 'if(NOT DEFINED MAINTAINER OR MAINTAINER STREQUAL "CHANGE-ME" OR MAINTAINER STREQUAL "")' + "\n  message(FATAL_ERROR \"Set CPACK_DEBIAN_PACKAGE_MAINTAINER in packaging/debian/metadata.cmake\")\nendif()\n")
        # Include after target declarations, not immediately after project().
        ensure_statement(document, "include(cmake/FeralDeb.cmake)", key: ["include", "cmake/FeralDeb.cmake"])
      end
    end

    private

    def deb_metadata(package)
      <<~CMAKE
        set(CPACK_PACKAGE_NAME "#{package}")
        set(CPACK_PACKAGE_VERSION "0.1.0")
        set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "#{@project.name} application")
        set(CPACK_DEBIAN_PACKAGE_MAINTAINER "CHANGE-ME")
        set(CPACK_DEBIAN_PACKAGE_SECTION "utils")
        set(CPACK_DEBIAN_PACKAGE_PRIORITY "optional")
        # Optional additional dependencies not discoverable from ELF linkage:
        # set(CPACK_DEBIAN_PACKAGE_DEPENDS "some-package")
      CMAKE
    end

    def deb_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND NOT CMAKE_CROSSCOMPILING)
          include(GNUInstallDirs)
          include("${CMAKE_CURRENT_LIST_DIR}/../packaging/debian/metadata.cmake")
          install(TARGETS ${PROJECT_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_BINDIR}" COMPONENT feral_runtime)
          set(CPACK_GENERATOR DEB)
          set(CPACK_PACKAGING_INSTALL_PREFIX "/usr")
          set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
          set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)
          set(CPACK_COMPONENTS_ALL feral_runtime)
          set(CPACK_DEB_COMPONENT_INSTALL ON)
          set(CPACK_DEBIAN_FERAL_RUNTIME_PACKAGE_NAME "${CPACK_PACKAGE_NAME}")
          set(CPACK_PACKAGE_DIRECTORY "${CMAKE_BINARY_DIR}/packages")
          include(CPack)
          add_custom_target(deb
            COMMAND "${CMAKE_COMMAND}" "-DMAINTAINER=${CPACK_DEBIAN_PACKAGE_MAINTAINER}"
              -P "${CMAKE_CURRENT_LIST_DIR}/../packaging/debian/validate.cmake"
            COMMAND "${CMAKE_CPACK_COMMAND}" -G DEB -C "$<CONFIG>" --config "${CMAKE_BINARY_DIR}/CPackConfig.cmake"
            DEPENDS ${PROJECT_NAME}
            WORKING_DIRECTORY "${CMAKE_BINARY_DIR}"
            USES_TERMINAL VERBATIM)
        endif()
      CMAKE
    end

    def deb_instructions
      <<~MD
        # Debian packaging

        Set the package version, maintainer (name and email), summary and section
        in metadata.cmake. Commit those edits before invoking Feral.

        Install the host prerequisites: CMake/CPack, a C++ compiler, dpkg and dpkg-dev.

        ~~~sh
        feral package
        ~~~

        Or without Feral:

        ~~~sh
        cmake -S . -B build/release -DCMAKE_BUILD_TYPE=Release
        cmake --build build/release --target deb
        ~~~

        Inspect the resulting package with dpkg-deb --info and dpkg-deb --contents.
        Install locally using apt install ./path-to-package.deb if desired.
        Add application-specific runtime assets, licenses and other files via
        CMake install rules with COMPONENT feral_runtime. Declare dependencies
        not inferred by dpkg-shlibdeps in metadata.cmake.
        This is binary packaging, not a Debian source package or archive submission.
      MD
    end
  end
end
