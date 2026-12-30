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
# The hybrid also has eight-way intermediate clock branches. Apply the
# same balanced split at every overloaded clock buffer, excluding leaves.
if {![string match clkbuf_* [$root getName]] || [string match *__f_* [$root getName]]} { continue }
incr root_index
set clk [[$root findITerm X] getNet]
set loads {}
foreach pin [$clk getITerms] {
    if {[$pin getIoType] eq "INPUT"} {
        lassign [lrange [$pin getAvgXY] end-1 end] x y
        lappend loads [list $x $y $pin]
    }
}
# Group the clock sinks into quadrants with equal buffer depth.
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
# Antenna repair has added multiple diode loads on five-sink
# signals, especially on SRAM data and long interconnects.
set split 0
foreach inst [$block getInsts] {
    # Small inverters can also receive a diode after global routing.
    switch -- [[$inst getMaster] getName] {
        sg13cmos5l_buf_1 -
        sg13cmos5l_buf_2 { set port X }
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
    set count [llength $loads]
    if {$count < 5} { continue }
    # Reserve at least one slot for a diode on local seven-load nets.
    # A single branch can serve the three rightmost sinks. Dispersed
    # signals and SRAM outputs still get full distribution.
    set upstream [[$inst findITerm A] getNet]
    set ram_output [expr {$upstream ne "NULL" && [string match resident_DOUT_*_net [$upstream getName]]}]
    if {!$ram_output && $count <= 7} {
        set points $loads
        lappend points [lrange [[$inst findITerm $port] getAvgXY] end-1 end]
        set span 0
        foreach axis {0 1} {
            set sorted [lsort -integer -index $axis $points]
            incr span [expr {[lindex $sorted end $axis] - [lindex $sorted 0 $axis]}]
        }
        if {$span < 180 * [$block getDbUnitsPerMicron]} {
            if {$count == 7} {
                set group {}
                set x 0
                set y 0
                foreach item [lrange [lsort -integer -index 0 $loads] end-2 end] {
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
    # Four antenna diodes landed on a four-receiver branch after routing.
    # Leave room for those diodes under the seven-load limit.
    set ordered [lsort -integer -index 0 $loads]
    set groups [expr {($count + 2) / 3}]
    for {set i 0} {$i < $groups} {incr i} {
        set first [expr {$i * $count / $groups}]
        set end [expr {($i + 1) * $count / $groups - 1}]
        set group {}
        set x 0
        set y 0
        foreach item [lrange $ordered $first $end] {
            lassign $item px py receiver
            incr x $px
            incr y $py
            lappend group $receiver
        }
        set size [llength $group]
        # One group of three receivers attracted nine diodes in
        # the first hybrid route. Give distant sinks separate local taps.
        set extent 0
        foreach axis {0 1} {
            set sorted [lsort -integer -index $axis [lrange $ordered $first $end]]
            incr extent [expr {[lindex $sorted end $axis] - [lindex $sorted 0 $axis]}]
        }
        if {$extent > 350 * [$block getDbUnitsPerMicron] && $count <= 7} {
            foreach entry [lrange $ordered $first $end] {
                lassign $entry px py receiver
                branch resident_split_[incr split] $net [list $receiver] $px $py
            }
        } else {
            branch resident_split_[incr split] $net $group [expr {$x/$size}] [expr {$y/$size}]
        }
    }
}
puts "Split $split branches for antenna headroom"
global_connect
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
check_placement -verbose
write_views
report_design_area_metrics
