module axi_skid_fwd_pipe #(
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

    logic                  out_valid;
    logic [DATA_WIDTH-1:0] out_data;

    assign s_ready = !out_valid || m_ready;
    assign m_valid = out_valid;
    assign m_data  = out_data;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid <= 1'b0;
            out_data  <= '0;
        end else if (s_ready) begin
            out_valid <= s_valid;
            if (s_valid) begin
                out_data <= s_data;
            end
        end
    end

endmodule
