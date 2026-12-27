#!/usr/bin/perl
# Loads PlayerList.dylib and runs it. macOS 15.4 and later only answer questions
# about what's playing when they come from one of its own programs, such as perl.
use strict;
use warnings;
use DynaLoader;

my $path = shift @ARGV or die "usage: players.pl /path/to/PlayerList.dylib\n";
my $library = DynaLoader::dl_load_file($path, 0) or die DynaLoader::dl_error() . "\n";
my $symbol = DynaLoader::dl_find_symbol($library, "veylit_list_players") or die "PlayerList has no entry point\n";
DynaLoader::dl_install_xsub("main::list_players", $symbol);
main::list_players();
