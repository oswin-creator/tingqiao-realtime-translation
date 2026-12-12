package cn.tingqiao.companion;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

public class ApkUpdateProvider extends ContentProvider {
    public boolean onCreate() { return true; }
    private File file(Uri uri) throws FileNotFoundException {
        try {
            if (!"cn.tingqiao.companion.updateprovider".equals(uri.getAuthority()) || uri.getPathSegments().size()!=1) throw new Exception();
            String name=uri.getLastPathSegment();
            if (name==null || !name.matches("TingQiao-Captions-Android-[0-9]+(?:\\.[0-9]+)+\\.apk")) throw new Exception();
            File dir=new File(getContext().getCacheDir(),"updates").getCanonicalFile();
            File result=new File(dir,name).getCanonicalFile();
            if (!dir.equals(result.getParentFile()) || !result.isFile()) throw new Exception();
            return result;
        } catch (Exception error) { throw new FileNotFoundException("Invalid update file"); }
    }
    public ParcelFileDescriptor openFile(Uri uri,String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new FileNotFoundException("Read only");
        return ParcelFileDescriptor.open(file(uri),ParcelFileDescriptor.MODE_READ_ONLY);
    }
    public String getType(Uri uri) { return "application/vnd.android.package-archive"; }
    public Cursor query(Uri uri,String[] projection,String selection,String[] args,String sort) {
        try {
            File f=file(uri); String[] columns=projection!=null?projection:new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE};
            MatrixCursor cursor=new MatrixCursor(columns); Object[] values=new Object[columns.length];
            for (int i=0;i<columns.length;i++) {
                if (OpenableColumns.DISPLAY_NAME.equals(columns[i])) values[i]=f.getName();
                else if (OpenableColumns.SIZE.equals(columns[i])) values[i]=f.length();
            }
            cursor.addRow(values); return cursor;
        } catch (FileNotFoundException e) { throw new IllegalArgumentException(e); }
    }
    public Uri insert(Uri uri,ContentValues values) { throw new UnsupportedOperationException(); }
    public int delete(Uri uri,String selection,String[] args) { throw new UnsupportedOperationException(); }
    public int update(Uri uri,ContentValues values,String selection,String[] args) { throw new UnsupportedOperationException(); }
}
