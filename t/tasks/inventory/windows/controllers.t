#!/usr/bin/perl

use strict;
use warnings;
use utf8;
use lib "t/lib";

use English qw(-no_match_vars);
use Test::Deep;
use Test::Exception;
use Test::MockModule;
use Test::More;
use Test::NoWarnings;
use UNIVERSAL::require;

use GLPI::Agent::Inventory;
use GLPI::Test::Utils;

BEGIN {
    # use mock modules for non-available ones
    push @INC, "t/lib/fake/windows" if $OSNAME ne "MSWin32";
}

GLPI::Agent::Task::Inventory::Win32::Controllers->require();

my %tests = (
    "microsoft-basic-display" => [
        {
            CAPTION        => "GeminiLake [UHD Graphics 600]",
            MANUFACTURER   => "Intel Corporation",
            NAME           => "GeminiLake [UHD Graphics 600]",
            PCISUBSYSTEMID => "0000:0000",
            PRODUCTID      => "3185",
            TYPE           => "Adaptador de Vídeo Básico da Microsoft",
            VENDORID       => "8086",
            PCISLOT        => "00:02.0",
            PNPDEVICEID    => 'PCI\VEN_8086&DEV_3185&SUBSYS_00000000&REV_06\3&11583659&0&10',
        }
    ],
);

plan tests => (2 * scalar keys %tests) + 2;

my $inventory = GLPI::Agent::Inventory->new();

my $module = Test::MockModule->new(
    "GLPI::Agent::Task::Inventory::Win32::Controllers"
);

my $tools_module = Test::MockModule->new(
    "GLPI::Agent::Tools::Win32"
);

foreach my $test (keys %tests) {
    $module->mock(
        "getWMIObjects",
        mockGetWMIObjects($test)
    );

    $tools_module->mock(
        "_getRegistryKey",
        mockGetRegistryKey($test)
    );

    my @controllers = GLPI::Agent::Task::Inventory::Win32::Controllers::_getControllers(
        datadir => "share",
    );
    cmp_deeply(
        \@controllers,
        $tests{$test},
        "$test: parsing"
    );
    lives_ok {
        $inventory->addEntry(section => "CONTROLLERS", entry => $_)
            foreach @controllers;
    } "$test: registering";
}

subtest 'keep same-model adapters with distinct PnP instance IDs' => sub {
    my $pci_id = 'PCI\VEN_14E4&DEV_165F&SUBSYS_05E51028&REV_00';
    my $first = $pci_id . '\000020474790784200';
    my $second = $pci_id . '\000020474790784401';
    my $without_slot = 'PCI\VEN_14E4&DEV_165F\000020474790784602';
    my $duplicate = lc($second);
    $duplicate =~ s{\\}{\\\\}g;

    $module->mock('getWMIObjects', sub {
        my (%params) = @_;
        return unless $params{class} eq 'CIM_LogicalDevice';
        return map { +{ Name => 'Broadcom adapter', Caption => 'Broadcom adapter', PNPDeviceID => $_ } }
            ($second, $first, $duplicate, $without_slot, 'USB\VID_0BDA&PID_8153\001000001');
    });
    $tools_module->mock('_getRegistryKey', sub { return; });

    my @controllers = GLPI::Agent::Task::Inventory::Win32::Controllers::_getControllers(datadir => 'share');
    is_deeply([map { $_->{PNPDEVICEID} } @controllers], [$second, $first, $without_slot], 'one record per PCI device instance');
    ok(!(grep { exists $_->{PCISLOT} } @controllers), 'controller inventory omits unreported PCI locations');

    my $inventory = GLPI::Agent::Inventory->new();
    $inventory->addEntry(section => 'CONTROLLERS', entry => $_) for @controllers;
    is_deeply([map { $_->{PNPDEVICEID} } @{$inventory->getSection('CONTROLLERS')}],
        [$second, $first, $without_slot], 'inventory retains controller instance IDs');
};
