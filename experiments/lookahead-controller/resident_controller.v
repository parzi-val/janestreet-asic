`default_nettype none

module resident_controller (
    input  wire        clk, rst_n,
    input  wire        host_wr, host_rd,
    input  wire [7:0]  host_addr,
    input  wire [31:0] host_wdata,
    output wire [31:0] host_rdata,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe
);
    reg controller_mode;
    wire mode_register = host_addr == 8'h38;
    wire resident_access = !mode_register && !controller_mode;
    wire controller_access = !mode_register && controller_mode;
    wire resident_busy, controller_busy;
    wire [7:0] resident_out, resident_oe, controller_out, controller_oe;
    wire [31:0] resident_read, controller_read;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            controller_mode <= 0;
        else if (host_wr && mode_register && !resident_busy && !controller_busy &&
                 resident_oe == 0 && controller_oe == 0)
            controller_mode <= host_wdata[0];
    end

    assign gpio_out = controller_mode ? controller_out : resident_out;
    assign gpio_oe = controller_mode ? controller_oe : resident_oe;
    assign host_rdata = mode_register ? {31'b0, controller_mode} :
                        controller_mode ? controller_read : resident_read;

    resident_rules_core resident (
        .clk(clk), .rst_n(rst_n), .gpio_in(gpio_in),
        .host_wr(host_wr && resident_access), .host_rd(host_rd && resident_access),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(resident_read),
        .gpio_out(resident_out), .gpio_oe(resident_oe), .busy(resident_busy)
    );

    // Only change ownership when both engines are stopped and released.
    // The integrated gate latches the registered enable during the low phase.
    wire controller_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 controller_gate (
        .CLK(clk), .GATE(controller_mode), .GCLK(controller_clk)
    );
`else
    reg latched_enable;
    always @* if (!clk) latched_enable = controller_mode;
    assign controller_clk = clk && latched_enable;
`endif

    candidate_core controller (
        .clk(controller_clk), .rst_n(rst_n), .gpio_in(gpio_in),
        .host_wr(host_wr && controller_access), .host_rd(host_rd && controller_access),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(controller_read),
        .gpio_out(controller_out), .gpio_oe(controller_oe), .busy(controller_busy)
    );
endmodule

`default_nettype wire
