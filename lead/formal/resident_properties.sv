`default_nettype none

module resident_properties (
    input wire clk, rst_n, host_wr, host_rd,
    input wire [7:0] host_addr, gpio_in,
    input wire [31:0] host_wdata,
    output wire cover_tx_full, cover_rx_byte,
    output wire cover_contention, cover_stop_0, cover_stop_1
);
    wire [31:0] fifo_status_0, fifo_status_1;
    wire [7:0] gpio_oe_0, gpio_oe_1;
    wire running_0, running_1;
    wire stop_0 = host_wr && host_addr == 8'h00 && host_wdata[1];
    wire stop_1 = host_wr && host_addr == 8'h10 && host_wdata[1];
    wire rule_pending_0, rule_pending_1;
    wire pending_0, pending_1, ready_0, ready_1, read_table, write_table, choose_1, prefer_1;
    wire response_0, response_1;
    wire [7:0] address;
    wire [6:0] key_0, key_1;

    resident_dut dut (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr), .host_rd(host_rd),
        .host_addr(host_addr), .host_wdata(host_wdata), .gpio_in(gpio_in),
        .link_mode(1'b0), .link_wr(1'b0), .link_rd(1'b0),
        .link_addr(8'b0), .link_data(16'b0),
        .fifo_status_0(fifo_status_0), .fifo_status_1(fifo_status_1),
        .gpio_oe_0(gpio_oe_0), .gpio_oe_1(gpio_oe_1),
        .running_0(running_0), .running_1(running_1), .ready_0(ready_0), .ready_1(ready_1),
        .pending_0(pending_0), .pending_1(pending_1),
        .rule_pending_0(rule_pending_0), .rule_pending_1(rule_pending_1),
        .read_table(read_table), .write_table(write_table), .choose_1(choose_1),
        .response_0(response_0), .response_1(response_1), .prefer_1(prefer_1),
        .address(address), .key_0(key_0), .key_1(key_1)
    );

    wire grant_0 = read_table && !choose_1;
    wire grant_1 = read_table && choose_1;
    reg past_valid = 0;
    always @(posedge clk)
        past_valid <= 1;

    always @* begin
        if (!past_valid)
            assume (!rst_n);

        assert (fifo_status_0[2:0] <= 4 && fifo_status_0[5:3] <= 4);
        assert (fifo_status_1[2:0] <= 4 && fifo_status_1[5:3] <= 4);

        if (rst_n) begin
            assert (!rule_pending_0 || running_0);
            assert (!rule_pending_1 || running_1);
            assert (!pending_0 || running_0);
            assert (!pending_1 || running_1);
            if (grant_0)
                assert (ready_0 && !write_table && address == {1'b0, key_0});
            if (grant_1)
                assert (ready_1 && !write_table && address == {1'b1, key_1});
            assert (!(ready_0 || ready_1) || (grant_0 || grant_1));
            if (ready_0 && ready_1)
                assert (grant_1 == prefer_1);
        end
    end

    always @(posedge clk) begin
        if (past_valid && rst_n) begin
            assert (response_0 == $past(grant_0));
            assert (response_1 == $past(grant_1));
            if ($past(grant_0))
                assert (prefer_1);
            if ($past(grant_1))
                assert (!prefer_1);

            // A request that remains ready gets a grant within two cycles.
            if ($past(rst_n && ready_0) && ready_0)
                assert (grant_0);
            if ($past(rst_n && ready_1) && ready_1)
                assert (grant_1);

            if ($past(stop_0))
                assert (!running_0 && gpio_oe_0 == 0 && fifo_status_0[8:0] == 0);
            if ($past(stop_1))
                assert (!running_1 && gpio_oe_1 == 0 && fifo_status_1[8:0] == 0);
        end
    end

    assign cover_tx_full = rst_n && fifo_status_0[2:0] == 4;
    assign cover_rx_byte = rst_n && fifo_status_0[5:3] != 0;

    reg contention, previous_grant_0, previous_grant_1;
    reg drove_at_stop_0, drove_at_stop_1;
    always @(posedge clk) begin
        contention <= rst_n && ready_0 && ready_1;
        previous_grant_0 <= grant_0;
        previous_grant_1 <= grant_1;
        drove_at_stop_0 <= rst_n && stop_0 && host_wdata[0] && gpio_oe_0 != 0;
        drove_at_stop_1 <= rst_n && stop_1 && host_wdata[0] && gpio_oe_1 != 0;
    end

    assign cover_contention = past_valid && rst_n && contention &&
                              ((previous_grant_0 && response_0 && grant_1) ||
                               (previous_grant_1 && response_1 && grant_0));
    assign cover_stop_0 = past_valid && rst_n && drove_at_stop_0 && gpio_oe_0 == 0;
    assign cover_stop_1 = past_valid && rst_n && drove_at_stop_1 && gpio_oe_1 == 0;
endmodule

`default_nettype wire
