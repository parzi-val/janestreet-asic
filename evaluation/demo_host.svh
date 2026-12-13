// Include inside a pin bench after its raw register access tasks. An adapter
// can translate the fixture's logical register accesses to the candidate's ABI.
`ifdef DEMO_HOST_ADAPTER
    `include `DEMO_HOST_ADAPTER
`else
    task automatic write_reg(input [7:0] address, input [31:0] data);
        raw_write_reg(address, data);
    endtask

    task automatic read_reg(input [7:0] address, output [31:0] data);
        raw_read_reg(address, data);
    endtask
`endif
