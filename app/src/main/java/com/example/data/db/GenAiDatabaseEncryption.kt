package com.example.data.db

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import net.zetetic.database.sqlcipher.SQLiteDatabase
import net.zetetic.database.sqlcipher.SupportOpenHelperFactory

/**
 * Device-bound SQLCipher key management and plaintext-database migration.
 *
 * The database passphrase is random high-entropy hex wrapped by Android Keystore. There is no
 * plaintext-key fallback: if Android cannot unwrap it, opening fails rather than weakening the
 * store. Backup/recovery-key wrapping is a separate recovery-layer responsibility.
 */
object GenAiDatabaseEncryption {
    private const val DATABASE_NAME = "genai.db"
    private const val KEYSTORE = "AndroidKeyStore"
    private const val WRAPPING_KEY_ALIAS = "genai-db-wrap-v1"
    private const val PREFS = "genai-local-security"
    private const val WRAPPED_KEY = "wrapped_database_key"
    private const val WRAPPED_IV = "wrapped_database_key_iv"
    private const val GCM_TAG_BITS = 128
    private const val SQLITE_HEADER = "SQLite format 3\u0000"

    @Volatile private var nativeLoaded = false

    internal fun prepareAndCreateFactory(
        context: Context,
        databaseName: String = DATABASE_NAME,
        prefsName: String = PREFS,
        wrappingKeyAlias: String = WRAPPING_KEY_ALIAS,
    ): SupportOpenHelperFactory {
        ensureNativeLoaded()
        val appContext = context.applicationContext
        val database = appContext.getDatabasePath(databaseName)
        val passphrase = databasePassphrase(appContext, prefsName, wrappingKeyAlias)
        recoverInterruptedMigration(database, passphrase)
        migratePlaintextDatabaseIfNeeded(database, passphrase)
        cleanupRetiredPlaintextAfterVerifiedOpen(database, passphrase)
        return SupportOpenHelperFactory(passphrase.toByteArray(Charsets.US_ASCII), null, true)
    }

    private fun ensureNativeLoaded() {
        if (nativeLoaded) return
        synchronized(this) {
            if (!nativeLoaded) {
                System.loadLibrary("sqlcipher")
                nativeLoaded = true
            }
        }
    }

    private fun databasePassphrase(context: Context, prefsName: String, wrappingKeyAlias: String): String {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val wrapped = prefs.getString(WRAPPED_KEY, null)
        val iv = prefs.getString(WRAPPED_IV, null)
        if (wrapped != null && iv != null) {
            return unwrapPassphrase(Base64.decode(wrapped, Base64.NO_WRAP), Base64.decode(iv, Base64.NO_WRAP), wrappingKeyAlias)
        }

        val passphrase = randomHex(32)
        val (encrypted, encryptionIv) = wrapPassphrase(passphrase, wrappingKeyAlias)
        val committed = prefs.edit()
            .putString(WRAPPED_KEY, Base64.encodeToString(encrypted, Base64.NO_WRAP))
            .putString(WRAPPED_IV, Base64.encodeToString(encryptionIv, Base64.NO_WRAP))
            .commit()
        check(committed) { "Could not persist the wrapped local database key." }
        return passphrase
    }

    private fun randomHex(byteCount: Int): String {
        val bytes = ByteArray(byteCount)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    private fun wrappingKey(wrappingKeyAlias: String): java.security.Key {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        if (!store.containsAlias(wrappingKeyAlias)) {
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
            generator.init(
                KeyGenParameterSpec.Builder(
                    wrappingKeyAlias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generator.generateKey()
        }
        return store.getKey(wrappingKeyAlias, null)
    }

    private fun wrapPassphrase(passphrase: String, wrappingKeyAlias: String): Pair<ByteArray, ByteArray> {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey(wrappingKeyAlias))
        return cipher.doFinal(passphrase.toByteArray(Charsets.US_ASCII)) to cipher.iv
    }

    private fun unwrapPassphrase(wrapped: ByteArray, iv: ByteArray, wrappingKeyAlias: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, wrappingKey(wrappingKeyAlias), GCMParameterSpec(GCM_TAG_BITS, iv))
        return String(cipher.doFinal(wrapped), Charsets.US_ASCII)
    }

    private fun encryptingFile(database: File) = File(database.parentFile, database.name + ".encrypting")
    private fun retiredFile(database: File) = File(database.parentFile, database.name + ".pre-encryption")

    internal fun isPlaintextSqliteFile(file: File): Boolean {
        if (!file.isFile || file.length() < SQLITE_HEADER.length) return false
        return file.inputStream().use { input ->
            val prefix = ByteArray(SQLITE_HEADER.length)
            var offset = 0
            while (offset < prefix.size) {
                val read = input.read(prefix, offset, prefix.size - offset)
                if (read < 0) break
                offset += read
            }
            offset == SQLITE_HEADER.length && String(prefix, Charsets.US_ASCII) == SQLITE_HEADER
        }
    }

    private fun sidecars(file: File): List<File> = listOf(
        File(file.path + "-wal"),
        File(file.path + "-shm"),
        File(file.path + "-journal"),
    )

    private fun deleteWithSidecars(file: File) {
        sidecars(file).forEach { if (it.exists() && !it.delete()) it.deleteOnExit() }
        if (file.exists() && !file.delete()) file.deleteOnExit()
    }

    private fun renameWithSidecars(source: File, target: File) {
        check(!target.exists()) { "Migration target already exists: ${target.name}" }
        check(source.renameTo(target)) { "Could not move ${source.name} during encryption migration." }
        sidecars(source).zip(sidecars(target)).forEach { (from, to) ->
            if (from.exists()) check(from.renameTo(to)) { "Could not move database sidecar during encryption migration." }
        }
    }

    private fun recoverInterruptedMigration(database: File, passphrase: String) {
        val encrypted = encryptingFile(database)
        val retired = retiredFile(database)
        if (database.exists() || !retired.exists()) return

        if (encrypted.exists()) {
            renameWithSidecars(encrypted, database)
            val migrationComplete = canOpenEncrypted(database, passphrase) &&
                encryptedFingerprint(database, passphrase) == plaintextFingerprint(retired)
            if (migrationComplete) {
                deleteWithSidecars(retired)
            } else {
                // The encrypted candidate was derived only from the retired plaintext file and
                // was never opened for new writes, so restoring the source is non-destructive.
                deleteWithSidecars(database)
                renameWithSidecars(retired, database)
            }
        } else {
            renameWithSidecars(retired, database)
        }
    }

    private fun migratePlaintextDatabaseIfNeeded(database: File, passphrase: String) {
        if (!database.exists() || !isPlaintextSqliteFile(database)) return
        if (database.length() == 0L) {
            deleteWithSidecars(database)
            return
        }

        val encrypted = encryptingFile(database)
        val retired = retiredFile(database)
        deleteWithSidecars(encrypted)
        deleteWithSidecars(retired)

        val plaintextFingerprint: DatabaseFingerprint
        SQLiteDatabase.openDatabase(
            database.absolutePath,
            null as SQLiteDatabase.CursorFactory?,
            SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.CREATE_IF_NECESSARY,
        ).use { source ->
            source.rawExecSQL("PRAGMA wal_checkpoint(FULL);")
            source.rawExecSQL("PRAGMA journal_mode=DELETE;")
            plaintextFingerprint = fingerprint(source)
            source.execSQL(
                "ATTACH DATABASE ? as encrypted KEY ?;",
                arrayOf(encrypted.absolutePath, passphrase),
            )
            source.rawExecSQL("SELECT sqlcipher_export('encrypted');")
            // sqlcipher_export deliberately does not carry user_version; Room needs it preserved.
            source.rawExecSQL("PRAGMA encrypted.user_version = ${plaintextFingerprint.userVersion};")
            source.execSQL("DETACH DATABASE encrypted;")
        }

        check(canOpenEncrypted(encrypted, passphrase)) { "Encrypted GenAI database failed verification." }
        val encryptedFingerprint = encryptedFingerprint(encrypted, passphrase)
        check(encryptedFingerprint == plaintextFingerprint) {
            "Encrypted GenAI database fingerprint mismatch"
        }

        renameWithSidecars(database, retired)
        try {
            renameWithSidecars(encrypted, database)
        } catch (failure: Throwable) {
            if (!database.exists()) renameWithSidecars(retired, database)
            throw failure
        }
        check(canOpenEncrypted(database, passphrase)) { "Migrated GenAI database failed final verification." }
        deleteWithSidecars(retired)
    }

    private fun cleanupRetiredPlaintextAfterVerifiedOpen(database: File, passphrase: String) {
        val retired = retiredFile(database)
        if (!database.exists() || isPlaintextSqliteFile(database) || !retired.exists()) return
        if (canOpenEncrypted(database, passphrase)) deleteWithSidecars(retired)
    }

    private data class DatabaseFingerprint(
        val userVersion: Long,
        val schema: List<String>,
        val tableCounts: Map<String, Long>,
    )

    private fun fingerprint(database: SQLiteDatabase): DatabaseFingerprint {
        val userVersion = database.rawQuery("PRAGMA user_version", emptyArray()).use { cursor ->
            cursor.moveToFirst()
            cursor.getLong(0)
        }
        val schema = database.rawQuery(
            """
                SELECT type, name, tbl_name, IFNULL(sql, '')
                FROM sqlite_master
                WHERE name NOT LIKE 'sqlite_%'
                ORDER BY type, name, tbl_name
            """.trimIndent(),
            emptyArray(),
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    add((0..3).joinToString("\u001f") { cursor.getString(it) ?: "" })
                }
            }
        }
        val tables = database.rawQuery(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
            emptyArray(),
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(cursor.getString(0))
            }
        }
        val counts = tables.associateWith { table ->
            database.rawQuery("SELECT COUNT(*) FROM \"$table\"", emptyArray()).use { cursor ->
                cursor.moveToFirst()
                cursor.getLong(0)
            }
        }
        return DatabaseFingerprint(userVersion, schema, counts)
    }

    private fun plaintextFingerprint(file: File): DatabaseFingerprint {
        SQLiteDatabase.openDatabase(
            file.absolutePath,
            null as SQLiteDatabase.CursorFactory?,
            SQLiteDatabase.OPEN_READONLY,
        ).use { database -> return fingerprint(database) }
    }

    private fun encryptedFingerprint(file: File, passphrase: String): DatabaseFingerprint {
        SQLiteDatabase.openDatabase(
            file.absolutePath,
            passphrase,
            null,
            SQLiteDatabase.OPEN_READONLY,
            null,
        ).use { database -> return fingerprint(database) }
    }

    private fun canOpenEncrypted(file: File, passphrase: String): Boolean = runCatching {
        SQLiteDatabase.openDatabase(
            file.absolutePath,
            passphrase,
            null,
            SQLiteDatabase.OPEN_READONLY,
            null,
        ).use { database ->
            database.rawQuery("PRAGMA integrity_check", emptyArray()).use { cursor ->
                cursor.moveToFirst() && cursor.getString(0) == "ok"
            }
        }
    }.getOrDefault(false)
}
