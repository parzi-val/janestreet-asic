task automatic write_reg(input [7:0] address, input [31:0] data);
    if (address == 8'h20) begin
        // The fixture assigns the 1-Wire pin to lane 1. Lane 0 owns SPI.
        raw_write_reg(8'h20, {16'b0, 8'h4f, data[7:0]});
    end else begin
        raw_write_reg(address[6] ? address - 8'h30 : address, data);
    end
endtask

task automatic read_reg(input [7:0] address, output [31:0] data);
    raw_read_reg(address[6] ? address - 8'h30 : address, data);
    if (address == 8'h20) begin
        if (data[15:8] !== 8'h4f) $fatal(1, "Unexpected PIO pad assignment %h", data);
        data = {24'b0, data[7:0]};
    end
endtask
