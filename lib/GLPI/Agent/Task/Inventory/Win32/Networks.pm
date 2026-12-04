package GLPI::Agent::Task::Inventory::Win32::Networks;

use strict;
use warnings;

use parent 'GLPI::Agent::Task::Inventory::Module';

use GLPI::Agent::Tools;
use GLPI::Agent::Tools::Network;
use GLPI::Agent::Tools::Win32;
use GLPI::Agent::Tools::Win32::Bluetooth;

use constant    category    => "network";

sub isEnabled {
    return 1;
}

sub doInventory {
    my (%params) = @_;

    my $inventory = $params{inventory};
    my (@gateways, @dns);

    foreach my $interface (_getInterfaces(
        glpi12_support => $inventory->supportsGlpiVersion('12.0.0'),
        glpi13_support => $inventory->supportsGlpiVersion('13.0.0')
    )) {
        push @gateways, $interface->{IPGATEWAY}
            if $interface->{IPGATEWAY};
        push @dns, $interface->{dns}
            if $interface->{dns};

        # Cleanup not necessary values
        delete $interface->{dns};
        delete $interface->{DNSDomain};
        delete $interface->{GUID};

        $inventory->addEntry(
            section => 'NETWORKS',
            entry   => $interface
        );
    }

    $inventory->setHardware({
        DEFAULTGATEWAY => join('/', uniq @gateways),
        DNS            => join('/', uniq @dns),
    });

}

sub _getInterfaces {
    my (%params) = @_;

    my @interfaces = getInterfaces(
        use_connection_name => $params{glpi13_support} ? 1 : 0
    )
        or return;

    my %statistics;

    if ($params{glpi12_support}) {
        my @modern_stats = getWMIObjects(
            moniker    => 'winmgmts://./root/StandardCimv2',
            class      => 'MSFT_NetAdapterStatisticsSettingData',
            properties => [ qw/Name ReceivedBytes SentBytes ReceivedPacketErrors OutboundPacketErrors/ ]
        );

        foreach my $stat (@modern_stats) {
            $statistics{$stat->{Name}} = {
                ifinbytes  => $stat->{ReceivedBytes},
                ifoutbytes => $stat->{SentBytes},
                ifinerrors  => $stat->{ReceivedPacketErrors},
                ifouterrors => $stat->{OutboundPacketErrors}
            } if $stat->{Name};
        }

        # Note: Despite their names, BytesReceivedPersec and BytesSentPersec in
        # Win32_PerfRawData_Tcpip_NetworkInterface actually represent total cumulative bytes,
        # not a rate per second.
        my @legacy_stats = getWMIObjects(
            class      => 'Win32_PerfRawData_Tcpip_NetworkInterface',
            properties => [ qw/Name BytesReceivedPersec BytesSentPersec PacketsReceivedErrors PacketsOutboundErrors/ ]
        );

        foreach my $stat (@legacy_stats) {
            # Keep modern stats if they exist (they map nicely by DESCRIPTION)
            # But populate legacy ones too for adapters that only show up here
            $statistics{$stat->{Name}} //= {
                ifinbytes  => $stat->{BytesReceivedPersec},
                ifoutbytes => $stat->{BytesSentPersec},
                ifinerrors  => $stat->{PacketsReceivedErrors},
                ifouterrors => $stat->{PacketsOutboundErrors}
            } if $stat->{Name};
        }
    }

    my $keys;
    $keys = getRegistryKey(
        path   => "HKEY_LOCAL_MACHINE/SYSTEM/CurrentControlSet/Control/Network/{4D36E972-E325-11CE-BFC1-08002BE10318}",
        # Important for remote inventory optimization
        required    => [ qw/PnpInstanceID MediaSubType/ ],
    ) if grep { $_->{PNPDEVICEID}} @interfaces;

    my %model_counts;
    foreach my $interface (@interfaces) {
        if ($interface->{PNPDEVICEID} && $interface->{PNPDEVICEID} =~ /^BTH/i) {
            my $parentInfo = getBluetoothParentInfo($interface->{PNPDEVICEID});
            if ($parentInfo) {
                $interface->{MANUFACTURER} = $parentInfo->{MANUFACTURER} if $parentInfo->{MANUFACTURER};
                $interface->{MODEL}        = $parentInfo->{MODEL}        if $parentInfo->{MODEL};
            }
        }

        if ($interface->{PNPDEVICEID} && !$interface->{TYPE}) {
            my $type = _getMediaType($interface->{PNPDEVICEID}, $keys);
            $interface->{TYPE} = $type if defined($type);
        }

        if ($params{glpi12_support}) {
            # The legacy WMI class Win32_PerfRawData_Tcpip_NetworkInterface lacks strict linkage properties (like MAC or GUID).
            # When multiple physical NICs of the exact same model exist, Windows natively assigns them sequential suffixes
            # (e.g. "_2", " _3") based on their PnP enumeration order. Since getInterfaces natively arrays them
            # in this exact same index order, we generate sequential lookup strings here to map them 1:1 reliably.
            my $lookup_base = $interface->{MODEL} || $interface->{DESCRIPTION} || '';
            my $lookup_name = $lookup_base;
            if ($lookup_base) {
                my $model_count = ++$model_counts{$lookup_base};
                $lookup_name .= ' _' . $model_count if $model_count > 1;
            }

            if (my $stat = ($lookup_name ? $statistics{$lookup_name} : undef)
                || ($interface->{MODEL} ? $statistics{$interface->{MODEL}} : undef)
                || ($interface->{connection_name} ? $statistics{$interface->{connection_name}} : undef)
                || ($interface->{DESCRIPTION} ? $statistics{$interface->{DESCRIPTION}} : undef)
            ) {
                # getInterfaces() duplicates adapters in the array if they have multiple IP addresses.
                # We track them by MAC and DESCRIPTION so we only inject one block of stats per physical card.
                my $seen_key = "seen_" . ($interface->{MACADDR} || '') . "_" . ($interface->{DESCRIPTION} || '');
                if (!$statistics{$seen_key}) {
                    $statistics{$seen_key} = 1;
                    $interface->{IFINBYTES}  = $stat->{ifinbytes};
                    $interface->{IFOUTBYTES} = $stat->{ifoutbytes};
                    $interface->{IFINERRORS}  = $stat->{ifinerrors};
                    $interface->{IFOUTERRORS} = $stat->{ifouterrors};
                }
            }
        }

        delete $interface->{connection_name};
    }

    return @interfaces;
}

sub _getMediaType {
    my ($deviceid, $keys) = @_;

    return unless defined $deviceid && $keys;

    my $subtype;

    foreach my $subkey_name (keys %{$keys}) {
        # skip variables
        next if $subkey_name =~ m{^/};
        my $subkey_connection = $keys->{$subkey_name}->{'Connection/'}
            or next;
        my $subkey_deviceid   = $subkey_connection->{'/PnpInstanceID'}
            or next;
        # Normalize PnpInstanceID
        $subkey_deviceid =~ s/\\\\/\\/g;
        if (lc($subkey_deviceid) eq lc($deviceid)) {
            $subtype = $subkey_connection->{'/MediaSubType'};
            last;
        }
    }

    return unless defined $subtype;

    return  $subtype eq '0x00000001' ? 'ethernet'  :
            $subtype eq '0x00000002' ? 'wifi'      :
            $subtype eq '0x00000007' ? 'bluetooth' :
                                       undef;
}

1;
