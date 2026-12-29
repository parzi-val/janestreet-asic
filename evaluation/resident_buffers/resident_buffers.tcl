source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
read_current_odb

set block [ord::get_db_block]
set master [[ord::get_db] findMaster sg13cmos5l_buf_8]

# Split off exactly the specified receivers, retaining the original driver.
proc branch {name source receivers x y} {
    global block master
    set buf [odb::dbInst_create $block $master $name]
    set target [odb::dbNet_create $block ${name}_net]
    $target setSigType [$source getSigType]
    [$buf findITerm A] connect $source
    [$buf findITerm X] connect $target
    foreach pin $receivers {
        if {[$pin getIoType] ne "INPUT"} { error "Unexpected load on $name" }
        $pin disconnect
        $pin connect $target
    }
    $buf setLocation $x $y
    $buf setPlacementStatus PLACED
}

set root_index 0
foreach root [$block getInsts] {
if {![string match clkbuf_0_* [$root getName]]} { continue }
incr root_index
set clk [[$root findITerm X] getNet]
set loads {}
foreach pin [$clk getITerms] {
    if {[$pin getIoType] eq "INPUT"} {
        lassign [lrange [$pin getAvgXY] end-1 end] x y
        lappend loads [list $x $y $pin]
    }
}
# Group the first-level sinks into quadrants with equal buffer depth.
if {[llength $loads] <= 7} { continue }
if {[llength $loads] ni {8 16}} { error "Recheck clock grouping for this placement" }
set loads [lsort -integer -index 0 $loads]
set quarter [expr {[llength $loads]/4}]
foreach half [list 0 [expr {2*$quarter}]] {
    set column [lsort -integer -index 1 [lrange $loads $half [expr {$half+2*$quarter-1}]]]
    foreach row [list 0 $quarter] {
        set x 0
        set y 0
        set group {}
        foreach entry [lrange $column $row [expr {$row+$quarter-1}]] {
            lassign $entry px py pin
            incr x $px
            incr y $py
            lappend group $pin
        }
        branch resident_clock_${root_index}_${half}_$row $clk $group [expr {$x/$quarter}] [expr {$y/$quarter}]
    }
}

}

set ram [$block findInst core.sram]
set box [$ram getBBox]
set gap [expr {6 * [$block getDbUnitsPerMicron]}]
foreach pin [$ram getITerms] {
    set name [[$pin getMTerm] getName]
    if {[regexp {^A_(MEN|REN|WEN)$} $name _ dir]} {
        set bit 0
    } elseif {![regexp {^A_(DIN|DOUT)\[([0-9]+)\]$} $name _ dir bit]} {
        continue
    }
    set net [$pin getNet]
    lassign [lrange [$pin getAvgXY] end-1 end] x y
    # Stay outside the macro on the edge carrying its data pins.
    if {abs($y - [$box yMax]) < abs($y - [$box yMin])} {
        set y [expr {[$box yMax] + $gap}]
    } else {
        set y [expr {[$box yMin] - $gap}]
    }
    set sinks [list $pin]
    if {$dir eq "DOUT"} {
        set sinks {}
        foreach receiver [$net getITerms] {
            if {[$receiver getIoType] eq "INPUT"} { lappend sinks $receiver }
        }
    }
    if {[llength $sinks]} { branch resident_${dir}_$bit $net $sinks $x $y }
}
# Routing adds antenna diodes after this step. Reserve a load on long
# seven-sink signals. The first failing spans were 428–613 microns.
set threshold [expr {350 * [$block getDbUnitsPerMicron]}]
set split 0
foreach inst [$block getInsts] {
    # Small inverters can also receive a diode after global routing.
    switch -- [[$inst getMaster] getName] {
        sg13cmos5l_buf_1 { set port X }
        sg13cmos5l_inv_1 { set port Y }
        default { continue }
    }
    set net [[$inst findITerm $port] getNet]
    if {$net eq "NULL" || [$net getSigType] ne "SIGNAL"} { continue }
    set loads {}
    foreach pin [$net getITerms] {
        if {[$pin getIoType] ne "INPUT"} { continue }
        lassign [lrange [$pin getAvgXY] end-1 end] x y
        lappend loads [list $x $y $pin]
    }
    # Routing added two and five protection diodes on the six-load
    # branches downstream of the SRAM output buffers (bits 7 and 15).
    # Group nearby sinks before routing so each half has diode headroom.
    if {$port eq "X" && [llength $loads] == 6} {
        set upstream [[$inst findITerm A] getNet]
        if {$upstream ne "NULL" && [string match resident_DOUT_*_net [$upstream getName]]} {
            set ordered [lsort -integer -index 0 $loads]
            foreach offset {0 3} {
                set group {}
                set x 0
                set y 0
                foreach item [lrange $ordered $offset [expr {$offset + 2}]] {
                    lassign $item px py receiver
                    incr x $px
                    incr y $py
                    lappend group $receiver
                }
                branch resident_split_[incr split] $net $group [expr {$x/3}] [expr {$y/3}]
            }
            continue
        }
    }
    if {[llength $loads] < 6} { continue }
    if {[llength $loads] == 6 || ([llength $loads] == 7 && $port eq "X")} {
        set points $loads
        lassign [lrange [[$inst findITerm $port] getAvgXY] end-1 end] x y
        lappend points [list $x $y]
        set span 0
        foreach axis {0 1} {
            set sorted [lsort -integer -index $axis $points]
            incr span [expr {[lindex $sorted end $axis] - [lindex $sorted 0 $axis]}]
        }
        # Six original loads can exceed the limit after two diodes.
        # Limit the extra buffering to geographically dispersed nets.
        if {$span < $threshold} { continue }
    }
    set group {}
    set x 0
    set y 0
    foreach item [lrange [lsort -integer -index 0 $loads] 0 3] {
        lassign $item px py receiver
        incr x $px
        incr y $py
        lappend group $receiver
    }
    branch resident_split_[incr split] $net $group [expr {$x/4}] [expr {$y/4}]
}
puts "Split $split branches for antenna headroom"
global_connect
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
check_placement -verbose
write_views
report_design_area_metrics
