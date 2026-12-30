package GLPI::Agent::Task::Inventory::Linux::ARM::CPU;

use strict;
use warnings;

use parent 'GLPI::Agent::Task::Inventory::Module';

use GLPI::Agent::Tools;
use GLPI::Agent::Tools::Linux;

use constant    category    => "cpu";

sub isEnabled {
    return canRead('/proc/cpuinfo');
}

sub doInventory {
    my (%params) = @_;

    my $inventory = $params{inventory};
    my $logger    = $params{logger};

    my @cpus = _getCPUsFromProc(
        logger  => $logger,
        file    => '/proc/cpuinfo'
    );

    # Originally we expect only one cpu, but on more recent cpus, we have more
    # than one core and name isn't correct. In that case, we need to switch to
    # lscpu parsing
    if (@cpus > 1) {
        @cpus = _getCPUsFromLscpu(
            logger  => $logger,
            command => 'lscpu'
        );
    }

    foreach my $cpu (@cpus) {
        $inventory->addEntry(
            section => 'CPUS',
            entry   => $cpu
        );
    }
}

sub _getCPUsFromProc {
    my @cpus;

    # https://github.com/joyent/libuv/issues/812
    foreach my $cpu (getCPUsFromProc(@_)) {
        push @cpus, {
            ARCH  => $cpu->{'cpu architecture'} && $cpu->{'cpu architecture'} =~ /^(\d+)/ && int($1) >= 8 ? 'aarch64' : 'arm',
            NAME  => $cpu->{'model name'} || $cpu->{processor}
        };
    }

    return @cpus;
}

my %fields = (
    ARCH            => qr/^Architecture$/i,
    NAME            => qr/^Model name$/i,
    CORE            => qr/^Core\(s\) per (socket|cluster)$/i,
    THREAD          => qr/^Thread\(s\) per core$/i,
    MANUFACTURER    => qr/^Vendor ID$/i,
    SPEED           => qr/^CPU max MHz$/i,
    _SOCKETS        => qr/^Socket\(s\)$/i,
    # Flags is the last field for each cpu
    _LAST_FIELD     => qr/^Flags$/i,
);
my @fields = keys(%fields);

sub _getCPUsFromLscpu {
    my (%params) = @_;

    my @output = getAllLines(%params)
        or return;

    my @cpus;
    my $sockets = 1;

    my $cpu = {
            ARCH            => "arm",
            CORE            => "1",
            THREAD          => "1",
            MANUFACTURER    => "ARM",
    };

    foreach my $line (@output) {
        my ($field, $value) = $line =~ /^([^:]+)\s*:\s*(.*)\s*$/
            or next;

        my $key = first { $field =~ $fields{$_} } @fields;
        next if empty($key);

        if ($key eq '_LAST_FIELD') {
            $cpu->{NAME} = ($cpu->{ARCH} // $cpu->{MANUFACTURER}) . " Processor"
                if empty($cpu->{NAME});
            # push a copy of current cpu for each socket
            push @cpus, map { { %{$cpu} } } 1..$sockets;
            next;
        }

        if ($key eq '_SOCKETS') {
            # Can be "-" when unknown
            $sockets = $value =~ /^([1-9]\d*)$/ ? int($1) : 1;
            next;
        }

        if ($key eq 'SPEED') {
            ($cpu->{$key}) = $value =~ /^(\d+)/;
        } else {
            $cpu->{$key} = $value;
        }
    }

    unless (@cpus) {
        $cpu->{NAME} = ($cpu->{ARCH} // $cpu->{MANUFACTURER}) . " Processor"
            if empty($cpu->{NAME});

        push @cpus, map { { %{$cpu} } } 1..$sockets;
    }

    return @cpus;
}

1;
