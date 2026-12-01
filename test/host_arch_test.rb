# frozen_string_literal: true

require "test_helper"
require "vagrant-vz/host_arch"

class HostArchTest < Minitest::Test
  Arch = VagrantPlugins::VZ::HostArch

  def test_normalize_accepts_both_spellings
    assert_equal "amd64", Arch.normalize("amd64")
    assert_equal "amd64", Arch.normalize("x86_64")
    assert_equal "arm64", Arch.normalize("arm64")
    assert_equal "arm64", Arch.normalize("AArch64")
  end

  def test_normalize_ignores_unknown_and_missing
    assert_nil Arch.normalize(nil)
    assert_nil Arch.normalize("")
    assert_nil Arch.normalize("riscv64")
  end

  def test_other_architecture_is_a_mismatch
    assert Arch.mismatch?("arm64", "amd64")
    assert Arch.mismatch?("x86_64", "arm64")
  end

  def test_same_architecture_is_not
    refute Arch.mismatch?("amd64", "amd64")
    refute Arch.mismatch?("aarch64", "arm64")
  end

  def test_undeclared_or_unknown_is_never_a_mismatch
    refute Arch.mismatch?(nil, "amd64")
    refute Arch.mismatch?("riscv64", "arm64")
  end

  def test_host_is_one_of_the_two
    assert_includes %w[arm64 amd64], Arch.host
  end
end
