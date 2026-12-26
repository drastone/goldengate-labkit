import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.sql.*;

class SourceSql {
    public static void main(String[] args) {
        PrintStream out = new PrintStream(System.out, true, StandardCharsets.UTF_8);
        try (Connection connection = DriverManager.getConnection(args[0], "soe", "soe");
             Statement sql = connection.createStatement()) {
            connection.setAutoCommit(false);
            try (ResultSet identity = sql.executeQuery(
                     "select sys_context('USERENV','CON_NAME'), sys_context('USERENV','SERVER_HOST') from dual")) {
                if (!identity.next() || !args[1].equals(identity.getString(1)) || !args[2].equals(identity.getString(2))) {
                    throw new IllegalStateException("Not the configured isolated Source");
                }
            }
            String input = new String(System.in.readAllBytes(), StandardCharsets.UTF_8).strip();
            if (args[3].equals("workload")) {
                sql.execute("begin dbms_output.enable(null); end;");
                sql.execute(input);
                try (CallableStatement row = connection.prepareCall("begin dbms_output.get_line(?,?); end;")) {
                    row.registerOutParameter(1, Types.VARCHAR);
                    row.registerOutParameter(2, Types.INTEGER);
                    do {
                        row.execute();
                        if (row.getInt(2) != 0) break;
                        out.println(row.getString(1));
                    } while (true);
                }
            } else {
                // This Lab only reads single-column reference queries through this path.
                sql.execute("set transaction read only");
                for (String query : input.split(";")) {
                    query = query.strip();
                    if (query.isEmpty() || query.equalsIgnoreCase("set transaction read only")) continue;
                    try (ResultSet result = sql.executeQuery(query)) {
                        while (result.next()) out.println(result.getString(1));
                    }
                }
            }
            connection.rollback();
        } catch (Exception ex) {
            System.err.println(ex.getMessage());
            System.exit(1);
        }
    }
}
