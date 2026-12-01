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

    foreach my $cpu (_getCPUsFromProc(
        logger  => $logger,
        file    => '/proc/cpuinfo'
    )) {
        $inventory->addEntry(
            section => 'CPUS',
            entry   => $cpu
        );
    }
}

sub _getCPUsFromProc {
    my (%params) = @_;

    my @cpus;

    # https://github.com/joyent/libuv/issues/812
    foreach my $cpu (getCPUsFromProc(%params)) {
        my $proc = {
            ARCH  => $cpu->{'cpu architecture'} && $cpu->{'cpu architecture'} =~ /^(\d+)/ && int($1) >= 8 ? 'aarch64' : 'arm',
            NAME  => $cpu->{'model name'} || $cpu->{processor}
        };

        if (!empty($proc->{NAME}) && $proc->{NAME} =~ /^\d+$/) {
            my $model = _getCPUModel(
                id      => $cpu->{'cpu implementer'} // '',
                model   => $cpu->{'cpu part'}        // '',
                logger  => $params{logger},
            );
            $proc->{NAME} = $model unless empty($model);
        }

        push @cpus, $proc;
    }

    return @cpus;
}

my $models;

sub _getCPUModel {
    my (%params) = @_;

    return if empty($params{id}) || empty($params{model});

    return $models->{$params{id}}->{$params{model}}
        if exists($models->{$params{id}}) && !empty($models->{$params{id}}->{$params{model}});

    return $models->{$params{id}}->{$params{model}} = getFirstLine(
        command => [ 'lscpu', '--arm-id='.$params{id}, '--arm-model='.$params{model} ],
        %params
    );
}

# Used for unittest only to prefill $models hash ref
sub _setCPUModels {
    ($models) = @_;
}

1;
