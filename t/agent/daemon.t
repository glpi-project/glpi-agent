#!/usr/bin/perl

use strict;
use warnings;
use lib 't/lib';

use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use Test::Deep;
use Test::More;
use Test::MockModule;

use GLPI::Agent;
use GLPI::Agent::Config;
use GLPI::Agent::Logger;
use GLPI::Agent::Daemon;

plan tests => 14;

my $agent = GLPI::Agent::Daemon->new(
    libdir  => './lib'
);
$agent->{datadir} = './share';
$agent->{vardir}  = './var',

# Reset config to be able to run init() method with mandatory options
delete $agent->{config};
my $options = {
    'local'     => '.',
    # Keep Test backend on logger as call to init() will reset logger
    'logger'    => 'Test',
    # we force config to be loaded from file
    'conf-file' => 'resources/config/sample1',
    'config'    => 'file',
    # avoid to daemonize and avoid httpd interface
    'service'   => 1,
    'no-httpd'  => 1,
};

$agent->init(options => $options);

# But emulate this is a real conf by removing options backup
delete $agent->{config}->{_options};

# after init call, the member 'config' is defined and well blessed
ok (ref($agent->{config}) eq 'GLPI::Agent::Config');
ok (defined($agent->{config}->{'conf-file'}));
ok (scalar(@{$agent->{config}->{'no-task'}}) == 2);

# changing conf-file
$agent->{config}->{'conf-file'} = 'resources/config/daemon1';

# Test agent daemon reinit
$agent->reinit();

ok (defined($agent->{config}->{'no-task'}));
ok (scalar(@{$agent->{config}->{'no-task'}}) == 2);
ok (
    ($agent->{config}->{'no-task'}->[0] eq 'snmpquery' && $agent->{config}->{'no-task'}->[1] eq 'wakeonlan')
        || ($agent->{config}->{'no-task'}->[1] eq 'snmpquery' && $agent->{config}->{'no-task'}->[0] eq 'wakeonlan')
);
# Targets are Server target
ok (scalar($agent->getTargets()) == 1);

SKIP: {
    skip ('test for Windows only and with config in registry', 4)
        if ($OSNAME ne 'MSWin32' || $agent->{config}->{config} ne 'registry');

    my $testKey = 'tag';
    my $testValue = 'TEST_REGISTRY_VALUE';
    # change value in registry
    my $settingsInRegistry = GLPI::Test::Utils::openWin32Registry();
    $settingsInRegistry->{$testKey} = $testValue;

    my $keyInitialValue = $agent->{config}->{$testKey};
    $agent->{config}->{config} = 'registry';
    $agent->{config}->{'conf-file'} = '';
    ok ($agent->{config}->{config} eq 'registry');
    $agent->reinit();
    # key config must be set
    ok (defined $agent->{config}->{$testKey});
    # and must be the value set in registry
    ok ($agent->{config}->{$testKey} eq $testValue);

    # delete value in registry
    delete $settingsInRegistry->{$testKey};
    $agent->reinit();
    # must have default value which is initial value
    ok ($agent->{config}->{$testKey} eq $keyInitialValue);
}

SKIP: {
    skip ('forked processes are emulated by threads on Windows', 3)
        if $OSNAME eq 'MSWin32';

    # A task dying in its forked process must not let that process go back to
    # the daemon loop, or the parent would wait for it forever
    my $test_pid = $PID;
    my $started  = tempdir(CLEANUP => 1) . '/started';
    my $escaped  = $started . '-escaped';

    sub _touch {
        my ($file) = @_;
        open my $fh, '>', $file or die "touch error\n";
        close($fh);
    }

    my $module = Test::MockModule->new('GLPI::Agent::Daemon');
    $module->mock(
        runTaskReal => sub {
            _touch($started);
            die "task failure\n";
        }
    );

    my $completed = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 20;
        $agent->runTask(undef, 'Inventory');
        alarm 0;
        1;
    };
    my $error = $EVAL_ERROR;

    # Only the forked process can be there with another pid
    if ($PID != $test_pid) {
        _touch($escaped);
        exit(0);
    }

    ok ($completed, "runTask() returned after task failure") or diag($error);
    ok (-e $started, "task was started in a forked process");
    ok (! -e $escaped, "forked process exited after task failure");
}
