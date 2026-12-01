# frozen_string_literal: true

module VagrantPlugins
  module VZ
    # Candidate IP addresses for a guest, looked up by MAC address. Guests on
    # vfkit's NAT network get their address from macOS's built-in DHCP server
    # (bootpd), which records leases in /var/db/dhcpd_leases; the ARP table
    # covers guests whose lease is recorded under a DUID instead of the MAC.
    module DhcpLeases
      DEFAULT_PATH = "/var/db/dhcpd_leases"

      module_function

      # bootpd writes octets without leading zeros ("52:54:0:a:b:c"), so both
      # sides are normalized to that form before comparing.
      def normalize_mac(mac)
        mac.to_s.strip.downcase.split(":").map { |octet| octet.to_i(16).to_s(16) }.join(":")
      end

      # Parses the bootpd lease file into an array of hashes.
      def parse(text)
        leases = []
        current = nil
        text.each_line do |line|
          line = line.strip
          if line == "{"
            current = {}
          elsif line == "}"
            leases << current if current
            current = nil
          elsif current && (idx = line.index("="))
            current[line[0...idx]] = line[(idx + 1)..]
          end
        end
        leases
      end

      # All addresses leased to `mac`, newest lease first. Clients that
      # identify with a DUID (systemd-networkd, for one) are recorded under
      # the DUID instead, so the ARP table has to cover those.
      def find_ips(mac, path: DEFAULT_PATH)
        return [] unless File.readable?(path)

        find_ips_in_leases(mac, File.read(path))
      end

      def find_ips_in_leases(mac, text)
        want = normalize_mac(mac)
        parse(text)
          .select do |lease|
            hw = lease["hw_address"].to_s.sub(/\A\d+,/, "")
            !hw.empty? && normalize_mac(hw) == want
          end
          .sort_by { |lease| -lease["lease"].to_s.to_i(16) }
          .filter_map { |lease| lease["ip_address"] }
          .uniq
      end

      # Parses `arp -an` output, e.g.
      #   ? (192.168.64.3) at 52:54:0:12:34:56 on bridge100 ifscope [bridge]
      # Incomplete entries have no MAC and never match.
      def find_ips_in_arp(mac, arp_output)
        want = normalize_mac(mac)
        arp_output.to_s.each_line.filter_map do |line|
          m = line.match(/\((\d+\.\d+\.\d+\.\d+)\) at (\h{1,2}(?::\h{1,2}){5})/)
          m[1] if m && normalize_mac(m[2]) == want
        end.uniq
      end
    end
  end
end
