// Trace rows specify clock ticks, peer levels and the expected GPIO6
// drive (-1 for released, -2 for a transition window). No DUT internals.
always @(negedge clk)
    if (rst_n && (oe & 8'hbf) !== 0) $fatal(1, "Unexpected drive %h", oe);

initial begin : breadth
    integer fd, count, ticks, value, drive, events;
    string trace, expected;
    reg [31:0] status, got, wanted;
    if (!$value$plusargs("program=%s", program_path) ||
        !$value$plusargs("trace=%s", trace) || !$value$plusargs("expected=%s", expected))
        $fatal(1, "Missing peer arguments");
    fd = $fopen(trace, "r");
    if (!fd || $fscanf(fd, "%h", value) != 1) $fatal(1, "Missing idle level");
    peer_out = value;
    peer_enable = 8'hbf;
    repeat (6) @(negedge clk);
    rst_n = 1;
    repeat (6) @(negedge clk);
    write_reg(8'h20, 8'h40);
    load_program(program_path, 8'h40);
    write_reg(CONTROL, 1);
    count = 0;
    while ($fscanf(fd, "%d %h %d", ticks, value, drive) == 3) begin
        if (ticks <= 0) $fatal(1, "Invalid duration");
        @(negedge clk);
        peer_out = value;
        repeat (ticks - 1) @(negedge clk);
        if (drive == -1 && oe !== 0) $fatal(1, "Expected release at row %0d", count);
        if (drive >= 0 && (oe !== 8'h40 || out[6] !== drive[0]))
            $fatal(1, "Wrong reply row %0d, oe=%h out=%h", count, oe, out);
        count++;
    end
    if (!count || !$feof(fd)) $fatal(1, "Malformed trace");
    $fclose(fd);
    // Allow the on-chip CRC7 pass to finish after chip select rises.
    repeat (1200) @(negedge clk);
    read_reg(STATUS, status);
    if (status[3:0] !== 2 || oe !== 0) $fatal(1, "Program failed to halt cleanly %h", status);
    fd = $fopen(expected, "r");
    if (!fd) $fatal(1, "Missing oracle");
    events = 0;
    while ($fscanf(fd, "%h", wanted) == 1) begin
        read_reg(EVENT, got);
        if (got !== wanted) $fatal(1, "Report %0d got %h expected %h", events, got, wanted);
        events++;
    end
    if (!events || !$feof(fd)) $fatal(1, "Malformed oracle");
    $fclose(fd);
    read_reg(STATUS, status);
    if (status !== 0) $fatal(1, "Extra report %h", status);
    read_reg(DROPPED, status);
    if (status !== 0) $fatal(1, "Dropped report");
    $display("PASS %0d events, %0d peer intervals", events, count);
    $finish;
end
