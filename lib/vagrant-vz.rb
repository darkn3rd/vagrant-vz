# frozen_string_literal: true

require "pathname"

module VagrantPlugins
  module VZ
    lib_path = Pathname.new(File.expand_path("vagrant-vz", __dir__))
    autoload :Action, lib_path.join("action")
    autoload :Errors, lib_path.join("errors")

    # Root of the gem, used to find the locale files.
    def self.source_root
      @source_root ||= Pathname.new(File.expand_path("..", __dir__))
    end
  end
end

begin
  require "vagrant"
rescue LoadError
  raise "The vagrant-vz plugin must be run within Vagrant."
end

require "vagrant-vz/plugin"
