#!/usr/bin/perl

use strict;
use warnings;
use lib 't/lib';

use Test::Deep;
use Test::Exception;
use Test::MockModule;
use Test::More;
use Test::NoWarnings;
use UNIVERSAL::require;

use GLPI::Test::Inventory;
use GLPI::Agent::Tools::MacOS;

my %tests = (
    # Sample without any printer
    '10.6-macmini'      => [],
    'SPPrintersDataType' => [
        {
            NAME    => 'Brother HL-L2350DW',
            DRIVER  => 'Brother HL-L2350DW series CUPS',
            PORT    => 'usb://Brother/HL-L2350DW%20series?serial=E12345A6N789012',
        },
        {
            NAME    => 'Office LaserJet',
            DRIVER  => 'HP LaserJet 400 M401dn',
            PORT    => 'ipp://192.168.1.20/ipp/print',
        },
    ],
);

plan tests => (2 * scalar keys %tests) + 1;

my $module = Test::MockModule->new('GLPI::Agent::Tools::MacOS');

my $file;
$module->mock(
    getSystemProfilerInfos => sub {
        return $module->original('getSystemProfilerInfos')->(@_, file => $file);
    }
);

# Must be loaded after the mock as it imports getSystemProfilerInfos()
GLPI::Agent::Task::Inventory::MacOS::Printers->require();

foreach my $test (sort keys %tests) {
    $file = "resources/macos/system_profiler/$test";

    my $inventory = GLPI::Test::Inventory->new();
    lives_ok {
        GLPI::Agent::Task::Inventory::MacOS::Printers::doInventory(inventory => $inventory);
    } "$test: doInventory()";
    cmp_deeply(
        $inventory->getSection('PRINTERS') // [],
        $tests{$test},
        "$test: printers"
    );
}
