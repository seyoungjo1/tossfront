// 시험용: LanServer 를 PC 에서 띄운다 (java LanRun <폴더> <http 포트> <찾기 포트> <ms>)
import kr.tossfront.calendar.LanServer;
import java.io.File;
public class LanRun {
  public static void main(String[] a) throws Exception {
    LanServer s = new LanServer(new File(a[0]), "123456", "1.2.0", "test", n -> System.out.println("RECEIVED " + n));
    s.start(Integer.parseInt(a[1]), Integer.parseInt(a[2]));
    System.out.println("READY " + s.httpPort() + " " + s.findPort() + " " + LanServer.addresses());
    Thread.sleep(Long.parseLong(a[3]));
    s.stop();
  }
}
