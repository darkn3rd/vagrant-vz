# frozen_string_literal: true

require "test_helper"
require "vagrant-vz/dhcp_leases"

class DhcpLeasesTest < Minitest::Test
  Leases = VagrantPlugins::VZ::DhcpLeases

  LEASES = <<~TEXT
    {
    	name=old
    	ip_address=192.168.64.2
    	hw_address=1,a2:4:0:b:c:d
    	identifier=1,a2:4:0:b:c:d
    	lease=0x6740a000
    }
    {
    	name=ubuntu
    	ip_address=192.168.64.7
    	hw_address=1,a2:4:0:b:c:d
    	identifier=ff,f1:2:3
    	lease=0x6740b000
    }
    {
    	name=other
    	ip_address=192.168.64.9
    	hw_address=1,52:54:0:12:34:56
    	lease=0x6740c000
    }
  TEXT

  def test_normalize_mac_strips_leading_zeros
    assert_equal "a2:4:0:b:c:d", Leases.normalize_mac("A2:04:00:0B:0C:0D")
  end

  def test_newest_lease_first
    assert_equal %w[192.168.64.7 192.168.64.2], Leases.find_ips_in_leases("a2:04:00:0b:0c:0d", LEASES)
  end

  def test_unknown_mac
    assert_empty Leases.find_ips_in_leases("a2:04:00:0b:0c:0e", LEASES)
  end

  def test_arp_skips_incomplete_entries
    arp = "? (192.168.64.1) at 1e:0:0:0:0:64 on bridge100 ifscope permanent [bridge]\n" \
          "? (192.168.64.9) at (incomplete) on bridge100 ifscope [bridge]\n" \
          "? (192.168.64.3) at 52:54:0:12:34:56 on bridge100 ifscope [bridge]\n"
    assert_equal %w[192.168.64.3], Leases.find_ips_in_arp("52:54:00:12:34:56", arp)
  end

  def test_missing_file
    assert_empty Leases.find_ips("52:54:00:12:34:56", path: "/nonexistent/leases")
  end
end
