// Check drive ownership throughout each trace, not only at sampling points.
always @(posedge clk) begin
    if (rst_n && ((oe & 8'hbf) !== 0 || (peer_enable[6] && oe[6] !== 0)))
        $fatal(1, "Unexpected output or contention oe=%h", oe);
end

initial begin : replies
    string path;
    integer fd, level, ticks, expected, row, driven, active;
    reg [31:0] status;
    if (!$value$plusargs("program=%s", program_path) || !$value$plusargs("trace=%s", path))
        $fatal(1, "Missing image or trace");
    fd = $fopen(path, "r");
    if (!fd || $fscanf(fd, "%h", level) != 1) $fatal(1, "Missing idle");
    peer_out = level;
    peer_enable = 8'hff ^ (level & 8'h40);
    repeat (6) @(negedge clk);
    rst_n = 1;
    repeat (6) @(negedge clk);
    write_reg(8'h20, 8'h40);
    load_program(program_path, 8'h40);
    write_reg(CONTROL, 1);
    repeat (100) @(negedge clk);
    row = 0;
    driven = 0;
    active = 0;
    while ($fscanf(fd, "%d %h %d", ticks, level, expected) == 3) begin
        peer_out = level;
        peer_enable = 8'hff ^ (level & 8'h40);
        repeat (ticks) begin
            @(negedge clk);
            if (oe[6]) active++;
        end
        if ((expected == 2 && oe !== 0) ||
            ((expected == 0 || expected == 1) && (oe !== 8'h40 || out[6] !== expected[0])))
            $fatal(1, "row %0d expected %0d, oe=%h data=%h", row, expected, oe, out);
        if (expected == 0 || expected == 1) driven++;
        row++;
    end
    if (!$feof(fd) || !row) $fatal(1, "Bad trace");
    $fclose(fd);
    repeat (100) @(negedge clk);
    if (oe !== 0) $fatal(1, "Output not released");
    read_reg(STATUS, status);
    if (status[2] !== 0) $fatal(1, "Firmware fault");
    read_reg(DROPPED, status);
    if (status !== 0) $fatal(1, "Dropped reports");
    $display("PASS rows=%0d driven_samples=%0d drive_ticks=%0d", row, driven, active);
    $finish;
end
