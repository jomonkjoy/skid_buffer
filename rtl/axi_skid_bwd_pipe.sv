module axi_skid_bwd_pipe #(
    parameter int DATA_WIDTH = 32
) (
    input  logic                  clk,
    input  logic                  rst_n,

    // Upstream (Slave) interface
    input  logic                  s_valid,
    output logic                  s_ready,
    input  logic [DATA_WIDTH-1:0] s_data,

    // Downstream (Master) interface
    output logic                  m_valid,
    input  logic                  m_ready,
    output logic [DATA_WIDTH-1:0] m_data
);

    logic                  skid_valid;
    logic [DATA_WIDTH-1:0] skid_data;

    assign s_ready = !skid_valid;
    assign m_valid = skid_valid || s_valid;
    assign m_data  = skid_valid ? skid_data : s_data;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            skid_valid <= 1'b0;
            skid_data  <= '0;
        end else begin
            if (m_ready) begin
                skid_valid <= 1'b0;
            end else if (s_valid && !skid_valid) begin
                skid_valid <= 1'b1;
                skid_data  <= s_data;
            end
        end
    end

endmodule
