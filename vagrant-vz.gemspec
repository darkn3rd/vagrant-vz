# frozen_string_literal: true

require_relative "lib/vagrant-vz/version"

Gem::Specification.new do |spec|
  spec.name          = "vagrant-vz"
  spec.version       = VagrantPlugins::VZ::VERSION
  spec.authors       = ["Joaquin Menchaca"]
  spec.license       = "MIT"
  spec.summary       = "Vagrant provider for Apple Virtualization.framework using vfkit"
  spec.description   = "Runs Vagrant machines on macOS through Apple's Virtualization.framework " \
                       "(VZ), driven by the vfkit command-line hypervisor."
  spec.homepage      = "https://github.com/darkn3rd/vagrant-vz"
  spec.required_ruby_version = ">= 3.0"

  spec.files = Dir["lib/**/*", "locales/**/*", "README.md", "LICENSE"]
  spec.require_paths = ["lib"]
end
