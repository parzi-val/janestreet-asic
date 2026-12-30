// Include inside a pin bench after its raw register access tasks. An adapter
// can translate the fixture's logical register accesses to the candidate's ABI.
`ifdef DEMO_HOST_ADAPTER
    `include `DEMO_HOST_ADAPTER
`else
`ifdef HYBRID_BENCH
    bit mode_selected;
`endif
    task automatic write_reg(input [7:0] address, input [31:0] data);
`ifdef HYBRID_BENCH
        reg [31:0] mode_value;
        if (!mode_selected) begin
            raw_write_reg(8'h38, 1);
            raw_read_reg(8'h38, mode_value);
            if (mode_value !== 1) $fatal(1, "Reactive mode selection failed");
            mode_selected = 1;
        end
`endif
        raw_write_reg(address, data);
    endtask

    task automatic read_reg(input [7:0] address, output [31:0] data);
        raw_read_reg(address, data);
    endtask
`endif
