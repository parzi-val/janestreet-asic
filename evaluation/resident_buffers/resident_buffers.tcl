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

set root [$block findInst clkbuf_0_clk_regs]
set clk [[$root findITerm X] getNet]
set loads {}
foreach pin [$clk getITerms] {
    if {[$pin getIoType] eq "INPUT"} {
        lassign [lrange [$pin getAvgXY] end-1 end] x y
        lappend loads [list $x $y $pin]
    }
}
# Group the first-level sinks into quadrants with equal buffer depth.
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
        branch resident_clock_${half}_$row $clk $group [expr {$x/$quarter}] [expr {$y/$quarter}]
    }
}

set ram [$block findInst core.sram]
set box [$ram getBBox]
set gap [expr {6 * [$block getDbUnitsPerMicron]}]
foreach pin [$ram getITerms] {
    if {![regexp {^A_(DIN|DOUT)\[([0-9]+)\]$} [[$pin getMTerm] getName] _ dir bit]} { continue }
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
global_connect
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
check_placement -verbose
write_views
report_design_area_metrics
