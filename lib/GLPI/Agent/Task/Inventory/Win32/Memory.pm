package GLPI::Agent::Task::Inventory::Win32::Memory;

use strict;
use warnings;

use parent 'GLPI::Agent::Task::Inventory::Module';

use GLPI::Agent::Tools;
use GLPI::Agent::Tools::Win32;

use constant    category    => "memory";

our $runMeIfTheseChecksFailed =
    ["GLPI::Agent::Task::Inventory::Generic::Dmidecode"];

my @formFactorVal = qw/
    Unknown
    Other
    SIP
    DIP
    ZIP
    SOJ
    Proprietary
    SIMM
    DIMM
    TSOP
    PGA
    RIMM
    SODIMM
    SRIMM
    SMD
    SSMP
    QFP
    TQFP
    SOIC
    LCC
    PLCC
    BGA
    FPBGA
    LGA
/;

my @memoryTypeVal = qw/
    Unknown
    Other
    DRAM
    Synchronous DRAM
    Cache DRAM
    EDO
    EDRAM
    VRAM
    SRAM
    RAM
    ROM
    Flash
    EEPROM
    FEPROM
    EPROM
    CDRAM
    3DRAM
    SDRAM
    SGRAM
    RDRAM
    DDR
    DDR-2
/;

my @smbiodMemoryTypeVal = qw/
    Unknown
    Other
    Unknown
    DRAM
    EDRAM
    VRAM
    SRAM
    RAM
    ROM
    FLASH
    EEPROM
    FEPROM
    EPROM
    CDRAM
    3DRAM
    SDRAM
    SGRAM
    RDRAM
    DDR
    DDR2
    DDR2_FB-DIMM
    Reserved
    Reserved
    Reserved
    DDR3
    FBD2
    DDR4
    LPDDR
    LPDDR2
    LPDDR3
    LPDDR4
    Logical_non-volatile_device
    HBM
    HBM2
    DDR5
    LPDDR5
/;

my @memoryErrorProtection = (
    undef,
    'Other',
    undef,
    'None',
    'Parity',
    'Single-bit ECC',
    'Multi-bit ECC',
    'CRC',
);

sub isEnabled {
    return 1;
}

sub doInventory {
    my (%params) = @_;

    my $inventory = $params{inventory};

    foreach my $memory (_getMemories()) {
        $inventory->addEntry(
            section => 'MEMORIES',
            entry   => $memory
        );
    }
}

sub _getMemories {

    my $cpt = 0;
    my @memories;

    my %MemoryTag;
    my $PhysicalMemoryLocation;

    foreach my $object (getWMIObjects(
        class      => 'Win32_PhysicalMemory',
        properties => [ qw/
            Capacity Caption Description FormFactor Removable Speed MemoryType
            SerialNumber SMBIOSMemoryType Tag
        / ]
    )) {
        # Ignore ROM storages (BIOS ROM)
        my $type = $memoryTypeVal[$object->{MemoryType} // 0];
        next if !empty($type) && $type =~ /^ROM|Flash$/;

        # Try SMBIOS memory type in some cases
        $type = $smbiodMemoryTypeVal[$object->{SMBIOSMemoryType} // 2]
            if empty($type) || $type eq 'Unknown' || $type eq 'Other';

        my $capacity;
        $capacity = $object->{Capacity} / (1024 * 1024)
            if $object->{Capacity};

        my $memory = {
            CAPACITY     => $capacity,
            CAPTION      => $object->{Caption},
            DESCRIPTION  => $object->{Description},
            FORMFACTOR   => $formFactorVal[$object->{FormFactor} // 0],
            REMOVABLE    => $object->{Removable} ? 1 : 0,
            SPEED        => getCanonicalSpeed($object->{Speed}),
            TYPE         => $type // $memoryTypeVal[0],
            NUMSLOTS     => $cpt++,
            SERIALNUMBER => $object->{SerialNumber}
        };

        push @memories, $memory;

        # Keep a ref to later access memory module description
        $MemoryTag{$object->{Tag}} = $memory unless empty($object->{Tag});
    }

    foreach my $object (getWMIObjects(
        class      => 'Win32_PhysicalMemoryArray',
        properties => [ qw/
            MemoryErrorCorrection Tag
        / ]
    )) {
        next unless $object->{MemoryErrorCorrection} && $object->{Tag};

        unless ($PhysicalMemoryLocation) {
            $PhysicalMemoryLocation = {};
            foreach my $loc (getWMIObjects(
                class      => 'Win32_PhysicalMemoryLocation',
                properties => [ qw/
                    GroupComponent PartComponent
                / ]
            )) {
                next if empty($loc->{GroupComponent}) || empty($loc->{PartComponent});
                my ($GroupTag) = $loc->{GroupComponent} =~ /Win32_PhysicalMemoryArray.*Tag\s*=\s*"([^"]+)"/i
                    or next;
                my ($PartTag) = $loc->{PartComponent} =~ /Win32_PhysicalMemory.*Tag\s*=\s*"([^"]+)"/i
                    or next;
                push @{$PhysicalMemoryLocation->{$GroupTag}}, $PartTag;
            }
        }

        next unless $PhysicalMemoryLocation->{$object->{Tag}};

        foreach my $tag (@{$PhysicalMemoryLocation->{$object->{Tag}}}) {
            my $memory = $MemoryTag{$tag}
                or next;

            $memory->{MEMORYCORRECTION} =
                $memoryErrorProtection[$object->{MemoryErrorCorrection} // 0];
            if ($memory->{MEMORYCORRECTION} && $object->{MemoryErrorCorrection}>3) {
                $memory->{DESCRIPTION} .= " (".$memory->{MEMORYCORRECTION}.")";
            }
        }

    }

    return @memories;
}

1;
